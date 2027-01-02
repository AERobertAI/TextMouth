import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// FR78's phase 2 in a hosted `WKWebView`, driven through the coordinator
/// with made-up places and choices: Highlight each word, Move VoiceOver to
/// the spoken paragraph, Play from VoiceOver's place, Previous part and Next
/// part in a chapter longer than the view shows at once, and the book shown
/// one page at a time (FR95).
///
/// "VoiceOver" here is the page's own focus, which VoiceOver's cursor
/// follows, and the test's word for whether focus is in the view
/// (`FormattedTextHost.focusIsInView`): no test turns VoiceOver on. No
/// reader is made, and nothing speaks.
@MainActor
final class FormattedTextFollowingTests: XCTestCase {
    private typealias Fixtures = FormattedTextFixtures

    /// A place in chapter 0, or `chapter`.
    private func place(_ offset: Int, chapter: Int = 0) -> ReaderSpokenPlace {
        ReaderSpokenPlace(chapterIndex: chapter, offset: offset)
    }

    /// The id of the page's focused element in `host`, "" when none has
    /// focus: where VoiceOver's cursor would be.
    private func focused(in host: FormattedTextHost) async -> String {
        await host.coordinator.scriptState()["active"] as? String ?? "?"
    }

    /// Puts the page's focus on block `index`, as VoiceOver's own move
    /// does, and waits for the page's report of it to cross.
    private func moveVoiceOver(toBlock index: Int, in host: FormattedTextHost) async {
        await host.script("return textmouth.focusBlock(index)", ["index": index])
        _ = await host.coordinator.scriptState()
    }

    /// Changing how the braille pages are called must leave VoiceOver
    /// where it was. The visible number and the page break's name agree.
    func testPrintPageNamesChangeInPlaceUnderVoiceOver() async throws {
        let chapter = Chapter(text: "One.\n\nTwo.", pages: [
            PageBreak(label: "1", characterOffset: 0, printLabel: "47"),
            PageBreak(label: "2", characterOffset: 6),
        ])
        let host = FormattedTextHost(chapters: [chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        host.focusIsInView = true
        await moveVoiceOver(toBlock: 1, in: host)
        let focus = await focused(in: host)
        XCTAssertEqual(focus, "b1")

        for usePrint in [true, false] {
            host.coordinator.reader?.usesPrintPageNumbers = { usePrint }
            host.coordinator.settingsChanged()
            let labels = await host.script("""
                return Array.from(document.querySelectorAll('[role="doc-pagebreak"]'),
                  page => [page.getAttribute('aria-label'), page.textContent])
                """) as? [[String]]
            XCTAssertEqual(labels, [usePrint ? ["Page 47", "47"] : ["Page 1", "1"], ["Page 2", "2"]])
            let now = await focused(in: host)
            XCTAssertEqual(now, focus)
            XCTAssertEqual(host.settled.count, 1, "The page was reloaded")
        }
    }

    // MARK: - Highlight Each Word

    /// With Highlight each word off the sentence alone is painted; turning
    /// it off and on repaints the page at once, with no new place from the
    /// reader, and changes nothing else in the document.
    func testHighlightEachWordOffPaintsTheSentenceAlone() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(sample.mark("second").lowerBound + 3)) else { return }
        let both = await host.coordinator.scriptState()
        guard both["paints"] as? Bool == true else {
            throw XCTSkip("This WebKit has no CSS Custom Highlight, so the page paints nothing")
        }
        XCTAssertEqual(both["word"] as? [String], ["Second"])
        XCTAssertEqual(both["sentence"] as? [String], ["Second sentence here."])

        host.following.highlightsEachWord = false
        host.coordinator.settingsChanged()
        let sentenceOnly = await host.coordinator.scriptState()
        XCTAssertEqual(sentenceOnly["word"] as? [String], [], "the word is painted with Highlight each word off")
        XCTAssertEqual(sentenceOnly["sentence"] as? [String], ["Second sentence here."])
        XCTAssertEqual(sentenceOnly["currentBlocks"] as? [String], ["b8"])

        // Speech moves on: still the sentence alone.
        host.coordinator.show(place(sample.mark("last").lowerBound))
        let moved = await host.coordinator.scriptState()
        XCTAssertEqual(moved["word"] as? [String], [])
        XCTAssertEqual(moved["sentence"] as? [String], ["Last paragraph. "])

        host.following.highlightsEachWord = true
        host.coordinator.settingsChanged()
        let again = await host.coordinator.scriptState()
        XCTAssertEqual(again["word"] as? [String], ["Last"])
        XCTAssertEqual(again["otherChanges"] as? Int, 0, "the setting changed the document beyond aria-current")
    }

    // MARK: - Move VoiceOver to the Spoken Paragraph

    /// With the setting on, VoiceOver in the text goes to each new
    /// paragraph speech reaches, by the page's focus alone (the view is
    /// never given the keyboard). It is never brought in from outside the
    /// text, never pulled back to a paragraph speech has not left, and left
    /// where it is once it has gone out or the setting is off.
    func testVoiceOverMovesWithTheSpeechOnlyWhileItIsInTheText() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        host.following.movesVoiceOver = true

        // VoiceOver is outside the text: speech moves, and nothing takes focus.
        host.coordinator.show(place(sample.mark("second").lowerBound))
        var active = await focused(in: host)
        XCTAssertEqual(active, "", "VoiceOver was brought into the text from outside it")

        // VoiceOver comes into the text, and speech reaches a new paragraph.
        host.focusIsInView = true
        host.coordinator.show(place(sample.mark("p1").lowerBound))
        active = await focused(in: host)
        XCTAssertEqual(active, "b1", "VoiceOver did not move to the spoken paragraph")
        XCTAssertEqual(host.coordinator.focusedBlock, 1, "the page did not report VoiceOver's move")

        // The person reads ahead; speech goes on inside its paragraph.
        await moveVoiceOver(toBlock: 3, in: host)
        host.coordinator.show(place(sample.mark("emoji").lowerBound))
        active = await focused(in: host)
        XCTAssertEqual(active, "b3", "a tick inside the spoken paragraph pulled VoiceOver back")

        // Speech reaches the next paragraph: VoiceOver goes with the book.
        host.coordinator.show(place(sample.mark("rtl").lowerBound))
        active = await focused(in: host)
        XCTAssertEqual(active, "b2")

        // VoiceOver leaves the text: nothing pulls it back.
        host.focusIsInView = false
        host.coordinator.show(place(sample.mark("intro").lowerBound))
        active = await focused(in: host)
        XCTAssertEqual(active, "b2", "the page took focus again after VoiceOver left the text")

        // Back in the text with the setting off: speech moves alone.
        host.focusIsInView = true
        host.following.movesVoiceOver = false
        host.coordinator.show(place(sample.mark("body").lowerBound))
        let last = await host.coordinator.scriptState()
        XCTAssertEqual(last["active"] as? String, "b2", "VoiceOver moved with the setting off")
        XCTAssertEqual(last["currentBlocks"] as? [String], ["b7"])
        XCTAssertEqual(last["otherChanges"] as? Int, 0)
        XCTAssertEqual(last["live"] as? Int, 0)
        XCTAssertEqual(host.focusRequests, 0, "the view was given the keyboard, which only a command of the person's may do")
    }

    /// VoiceOver can leave the keyboard in the text when it moves to
    /// another control. Even with following on, speech must leave it there.
    func testFollowingDoesNotBringVoiceOverBackFromAnotherControl() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        host.focusIsInView = true
        host.following.movesVoiceOver = true
        await moveVoiceOver(toBlock: 3, in: host)
        host.voiceOverIsElsewhere = true
        host.coordinator.show(place(sample.mark("p1").lowerBound))
        let outside = await focused(in: host)
        XCTAssertEqual(outside, "b3")
        host.voiceOverIsElsewhere = false
        host.windowIsActive = false
        host.coordinator.show(place(sample.mark("rtl").lowerBound))
        let behind = await focused(in: host)
        XCTAssertEqual(behind, "b3")

        // A link question and the pause after leaving it hold focus too.
        host.windowIsActive = true
        var now = Date(timeIntervalSinceReferenceDate: 1_000)
        host.coordinator.now = { now }
        host.coordinator.linkPressed(URL(string: "https://example.org/"))
        XCTAssertNotNil(host.coordinator.linkQuestion)
        host.coordinator.show(place(sample.mark("second").lowerBound))
        let asking = await focused(in: host)
        XCTAssertEqual(asking, "b3")
        host.coordinator.endLinkQuestion()
        host.coordinator.show(place(sample.mark("p1").lowerBound))
        let justBack = await focused(in: host)
        XCTAssertEqual(justBack, "b3")
        now = now.addingTimeInterval(6)
        host.coordinator.show(place(sample.mark("rtl").lowerBound))
        let resumed = await focused(in: host)
        XCTAssertEqual(resumed, "b2")
    }

    /// With the setting on and VoiceOver in the text, speech that crosses
    /// into the next chapter loads it, and VoiceOver lands on its spoken
    /// paragraph; with the setting off the page stays, as it always did.
    func testVoiceOverGoesWithTheSpeechIntoTheNextChapter() async throws {
        let sample = Fixtures.sample()
        let next = Chapter(title: "Two", text: "Another chapter. It has two sentences.\n\nAnd a second paragraph.")
        let host = FormattedTextHost(chapters: [sample.chapter, next])
        defer { host.takeDown() }
        guard await host.load(place(sample.mark("second").lowerBound)) else { return }
        host.focusIsInView = true

        let loads = host.settled.count
        host.coordinator.show(place(next.text.utf16Length - 5, chapter: 1))
        _ = await host.coordinator.scriptState()
        XCTAssertEqual(host.settled.count, loads, "the view changed chapter under VoiceOver with the setting off")

        // The setting on, and speech a little further: the view goes only as
        // speech itself moves.
        host.following.movesVoiceOver = true
        host.coordinator.show(place(next.text.utf16Length - 3, chapter: 1))
        let settled = await host.wait { host.settled.count > loads }
        XCTAssertTrue(settled, "the spoken chapter's page did not load")
        let state = await host.coordinator.scriptState()
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1)
        XCTAssertEqual(state["active"] as? String, "b1", "VoiceOver did not land on the spoken paragraph of the new chapter")
        XCTAssertEqual(state["currentBlocks"] as? [String], ["b1"])
        XCTAssertEqual(host.focusRequests, 0)
    }

    // MARK: - Play from VoiceOver's Place

    /// With the setting on and the book paused, Play asked for from
    /// VoiceOver's place plays from the start of VoiceOver's paragraph. It
    /// leaves Play alone (false) when VoiceOver is outside the text or on no
    /// paragraph, on the paragraph speech stopped in, while the book plays,
    /// and with the setting off.
    func testPlayFromVoiceOversPlacePlaysFromItsParagraph() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(sample.mark("second").lowerBound)) else { return }
        host.following.playsFromVoiceOverPlace = true
        let coordinator = host.coordinator

        XCTAssertFalse(coordinator.playFromVoiceOverPlace(), "VoiceOver is outside the text")
        host.focusIsInView = true
        XCTAssertFalse(coordinator.playFromVoiceOverPlace(), "VoiceOver is on no paragraph")

        await moveVoiceOver(toBlock: 2, in: host)
        XCTAssertEqual(coordinator.focusedBlock, 2)
        XCTAssertTrue(coordinator.playFromVoiceOverPlace())
        XCTAssertEqual(host.played, [place(sample.mark("rtl").lowerBound)], "the book did not play from the paragraph's start")

        // On the paragraph speech stopped in, Play resumes: it is left alone.
        await moveVoiceOver(toBlock: 8, in: host)
        XCTAssertFalse(coordinator.playFromVoiceOverPlace(), "Play on the spoken paragraph must resume, not start it over")

        await moveVoiceOver(toBlock: 2, in: host)
        host.isPaused = false
        XCTAssertFalse(coordinator.playFromVoiceOverPlace(), "the book is playing: Play/Pause pauses")
        host.isPaused = true
        host.focusIsInView = false
        XCTAssertFalse(coordinator.playFromVoiceOverPlace(), "VoiceOver left the text")
        host.focusIsInView = true
        host.following.playsFromVoiceOverPlace = false
        XCTAssertFalse(coordinator.playFromVoiceOverPlace(), "the setting is off")
        XCTAssertEqual(host.played.count, 1)
    }

    // MARK: - Previous Part and Next Part

    /// A chapter of three parts and more: over three times what the view
    /// shows at once.
    private func longChapter() -> Chapter {
        Chapter(title: "Long", text: (0..<24_000).map { "Paragraph \($0) goes here." }.joined(separator: "\n\n"))
    }

    /// Holds a page's load until a test opens it, so the test can act while
    /// the page is still loading, however fast the machine.
    @MainActor
    private final class LoadGate {
        /// Whether loads may go on.
        var isOpen = false
    }

    /// Whether `host`'s page has the Previous part and the Next part button.
    private func partButtons(in host: FormattedTextHost) async -> [Bool] {
        let found = await host.script(
            "return [previous, next].map((id) => document.getElementById(id) !== null)",
            ["previous": FormattedTextScript.previousPartID, "next": FormattedTextScript.nextPartID]
        )
        return found as? [Bool] ?? []
    }

    /// Presses the page's button `id`, as VoiceOver's press does, and waits
    /// for the page the press loads; false when none settled.
    private func press(_ id: String, in host: FormattedTextHost) async -> Bool {
        let before = host.settled.count
        await host.script("document.getElementById(id).click()", ["id": id])
        return await host.wait { host.settled.count > before }
    }

    /// A long chapter's first window has Next part alone. Pressed, it shows
    /// the text that follows, from the character the window ended at, with
    /// focus on its first paragraph and both buttons; Previous part goes
    /// back, with focus on the last paragraph. A chapter shown whole has
    /// neither button.
    func testNextPartAndPreviousPartShowTheNeighboringText() async throws {
        let chapter = longChapter()
        let host = FormattedTextHost(chapters: [chapter, Chapter(title: "Short", text: "A short chapter.")])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        let first = try XCTUnwrap(host.coordinator.shown?.window)
        XCTAssertEqual(first.lowerBound, 0)
        XCTAssertLessThan(first.upperBound, chapter.text.utf16Length, "the fixture's chapter fits in one window")
        var buttons = await partButtons(in: host)
        XCTAssertEqual(buttons, [false, true], "the first window's buttons")

        var loaded = await press(FormattedTextScript.nextPartID, in: host)
        XCTAssertTrue(loaded, "Next part loaded nothing")
        let second = try XCTUnwrap(host.coordinator.shown?.window)
        XCTAssertEqual(second.lowerBound, first.upperBound, "text was left out or shown twice between the parts")
        XCTAssertTrue(host.coordinator.isReady)
        var active = await focused(in: host)
        XCTAssertEqual(active, "b0", "focus is not on the next part's first paragraph")
        XCTAssertEqual(host.focusRequests, 1)
        buttons = await partButtons(in: host)
        XCTAssertEqual(buttons, [true, true], "a middle window's buttons")

        loaded = await press(FormattedTextScript.previousPartID, in: host)
        XCTAssertTrue(loaded, "Previous part loaded nothing")
        XCTAssertEqual(host.coordinator.shown?.window, first)
        let lastBlock = (host.coordinator.chapter?.blocks.count ?? 0) - 1
        active = await focused(in: host)
        XCTAssertEqual(active, "b\(lastBlock)", "focus is not on the previous part's last paragraph")

        // A chapter shown whole has no parts.
        host.coordinator.now = { Date().addingTimeInterval(60) }
        guard await host.load(place(3, chapter: 1)) else { return }
        buttons = await partButtons(in: host)
        XCTAssertEqual(buttons, [false, false])
    }

    /// Return presses the part button that has the page's focus, as
    /// VoiceOver's press (VO-Space) does by the button's click: the app's key
    /// monitor leaves Return to the page while Previous part or Next part has
    /// focus, though Open Selected Book has the key in a reader window as
    /// everywhere, and WebKit presses the focused button with it. Nothing is
    /// left over for AppKit to answer with the alert sound. On a paragraph,
    /// Return stays the shortcut's.
    func testReturnPressesThePartButtonWithFocus() async throws {
        let host = FormattedTextHost(chapters: [longChapter()])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        let first = try XCTUnwrap(host.coordinator.shown?.window)
        let window = try XCTUnwrap(host.window as? SilentTestWindow)
        let webView = host.coordinator.webView
        let returnKey = try XCTUnwrap(keyDown(.return, in: window))

        // The host's window as a reader's, its web view holding the keyboard.
        window.identifier = NSUserInterfaceItemIdentifier("\(BookReaderWindowView.windowID)-AppWindow-1")
        XCTAssertEqual(KeyboardShortcutManager.windowKind(ofKeyWindow: window), .reader)
        XCTAssertTrue(window.makeFirstResponder(webView))
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("formatted-text-part-return"),
            installsEventMonitor: false,
            notificationCenter: NotificationCenter()
        )

        await moveVoiceOver(toBlock: 0, in: host)
        XCTAssertTrue(
            manager.handleKeyEvent(returnKey, keyWindow: window, firstResponder: webView),
            "Return on a paragraph was left to the page, not to the shortcut that has it"
        )

        await host.script("document.getElementById(id).focus()", ["id": FormattedTextScript.nextPartID])
        let active = await focused(in: host)
        XCTAssertEqual(active, FormattedTextScript.nextPartID, "Next part did not take focus")
        XCTAssertFalse(
            manager.handleKeyEvent(returnKey, keyWindow: window, firstResponder: webView),
            "a reader shortcut took Return from the focused Next part"
        )

        let before = host.settled.count
        window.sendEvent(returnKey)
        let loaded = await host.wait { host.settled.count > before }
        XCTAssertTrue(loaded, "Return on Next part loaded nothing")
        XCTAssertEqual(host.coordinator.shown?.window.lowerBound, first.upperBound, "Return did not show the next part")
        XCTAssertEqual(window.keysNoViewTook, 0, "the page left Return to AppKit, which sounds the alert for it")
        XCTAssertFalse(host.coordinator.partButtonHasFocus, "the old page's button focus outlived its page")
    }

    // MARK: - One Page at a Time (FR95)

    /// Two chapters of a book of four pages: page 2 begins in the middle of
    /// the first chapter's second paragraph, page 3 with the second chapter,
    /// after one without a word, and page 4 with its second paragraph.
    private func pagedHost() -> FormattedTextHost {
        let host = FormattedTextHost(chapters: [
            Chapter(title: "Quay", text: "The ferry left at noon.\n\nHalf of them stayed below. The others stood at the rail."),
            Chapter(title: "Blank", text: " \n"),
            Chapter(title: "Island", text: "Nobody met the boat.\n\nThe road went up."),
        ])
        host.pages = BookPages(breaks: [
            PageBreak(label: "1", chapterIndex: 0, characterOffset: 0),
            PageBreak(label: "2", chapterIndex: 0, characterOffset: 52),
            PageBreak(label: "3", chapterIndex: 2, characterOffset: 0),
            PageBreak(label: "4", chapterIndex: 2, characterOffset: 22),
        ])
        return host
    }

    /// The words the page shows in its blocks, and each page break's name.
    private func shownWords(in host: FormattedTextHost) async -> [String] {
        let found = await host.script("""
        return Array.from(document.querySelectorAll('[role=doc-pagebreak], [id^=b]'))
          .map((element) => element.getAttribute('aria-label') || element.textContent.trim());
        """)
        return found as? [String] ?? []
    }

    /// Select All in the middle of a book exports the paragraph without
    /// the inserted page number, a publisher's own page number, or either
    /// page button. The page still offers both buttons and announces the
    /// same page number, and nothing of it is styled another way afterwards.
    func testExportingAWholePageLeavesOutItsNavigation() async throws {
        let host = pagedHost()
        defer { host.takeDown() }
        guard await host.load(place(60)) else { return }
        await host.script("""
        const mark = document.createElement('i');
        mark.setAttributeNS('http://www.idpf.org/2007/ops', 'epub:type', 'pagebreak');
        mark.setAttribute('style', '-webkit-user-select: text !important;');
        mark.textContent = '7';
        document.body.append(mark);
        window.getSelection().selectAllChildren(document.body);
        """)
        // Empty attributes also matter to the book's own style sheet.
        let styles = "return Array.from(document.querySelectorAll('[style]'), (element) => element.getAttribute('style'))"
        let before = await host.script(styles) as? [String]
        XCTAssertEqual(before?.last, "-webkit-user-select: text !important;")
        var replies: [String?] = []
        host.coordinator.selectedTextForExport { replies.append($0) }
        let received = await host.wait { replies.count == 1 }
        XCTAssertTrue(received)
        let text = try XCTUnwrap(replies.first ?? nil)
        XCTAssertEqual(text.trimmingCharacters(in: .whitespacesAndNewlines), "The others stood at the rail.")
        let buttons = await partButtons(in: host)
        let words = await shownWords(in: host)
        XCTAssertEqual(buttons, [true, true])
        XCTAssertEqual(words, ["Page 2", "The others stood at the rail."])
        let after = await host.script(styles) as? [String]
        XCTAssertEqual(after, before, "Export changed the book's own rules for Copy")
    }

    /// The page turns as speech crosses into it, and holds still while
    /// VoiceOver is in the text, as a chapter does.
    func testThePageTurnsWithTheSpeechUnlessVoiceOverIsInTheText() async throws {
        let host = pagedHost()
        defer { host.takeDown() }
        guard await host.load(place(3)) else { return }
        XCTAssertEqual(host.coordinator.shown?.window, 0..<52)
        var words = await shownWords(in: host)
        XCTAssertEqual(words, ["Page 1", "The ferry left at noon.", "Half of them stayed below."])

        // Within the page nothing loads.
        host.coordinator.show(place(40))
        var current = await host.coordinator.scriptState()["currentBlocks"] as? [String]
        XCTAssertEqual(current, ["b1"])
        XCTAssertEqual(host.settled.count, 1)

        // Speech goes on to page 2 while VoiceOver is in the text: the page stays.
        host.focusIsInView = true
        host.coordinator.show(place(53))
        current = await host.coordinator.scriptState()["currentBlocks"] as? [String]
        XCTAssertEqual(current, [], "speech on another page was painted on this one")
        XCTAssertEqual(host.settled.count, 1, "the page turned under VoiceOver")

        // VoiceOver leaves: the page comes to the speech.
        host.focusIsInView = false
        guard await host.load(place(60)) else { return }
        XCTAssertEqual(host.coordinator.shown?.window, 52..<host.chapters[0].text.utf16Length)
        words = await shownWords(in: host)
        XCTAssertEqual(words, ["Page 2", "The others stood at the rail."])

        // Go to Spoken Passage turns the page whatever has focus.
        host.focusIsInView = true
        host.coordinator.show(place(25, chapter: 2))
        XCTAssertEqual(host.settled.count, 2)
        host.coordinator.goToSpokenPassage()
        let turned = await host.wait { host.settled.count == 3 }
        XCTAssertTrue(turned, "Go to Spoken Passage did not turn the page")
        words = await shownWords(in: host)
        XCTAssertEqual(words, ["Page 4", "The road went up."])
        XCTAssertEqual(host.focusRequests, 1, "only Go to Spoken Passage asks for focus")
    }

    /// Next page and Previous page go through the pages, over the chapters'
    /// ends and past a chapter without a word, and stand only where there is
    /// a page to go to. Both put VoiceOver on the page's first paragraph.
    func testNextPageAndPreviousPageGoThroughTheBookToTheFirstParagraph() async throws {
        let host = pagedHost()
        defer { host.takeDown() }
        host.focusIsInView = true
        guard await host.load(place(0)) else { return }
        var buttons = await partButtons(in: host)
        XCTAssertEqual(buttons, [false, true], "the book's first page has a page before it")
        let title = await host.script("return document.getElementById(id).textContent", ["id": FormattedTextScript.nextPartID])
        XCTAssertEqual(title as? String, "Next page")

        let onward = ["The others stood at the rail.", "Nobody met the boat.", "The road went up."]
        for expected in onward {
            let loaded = await press(FormattedTextScript.nextPartID, in: host)
            XCTAssertTrue(loaded, "Next page loaded nothing")
            let words = await shownWords(in: host)
            XCTAssertEqual(words.last, expected)
            let active = await focused(in: host)
            XCTAssertEqual(active, "b0", "Next page")
        }
        buttons = await partButtons(in: host)
        XCTAssertEqual(buttons, [true, false], "the book's last page has a page after it")

        for expected in onward.dropLast().reversed() + ["Half of them stayed below."] {
            let loaded = await press(FormattedTextScript.previousPartID, in: host)
            XCTAssertTrue(loaded, "Previous page loaded nothing")
            let words = await shownWords(in: host)
            XCTAssertEqual(words.last, expected)
            let active = await focused(in: host)
            XCTAssertEqual(active, "b0", "Previous page")
        }
        XCTAssertEqual(host.coordinator.chapter?.blocks.count, 2, "a page of one paragraph can't tell its first from its last")
        XCTAssertEqual(host.focusRequests, 2 * onward.count)
        XCTAssertTrue(host.played.isEmpty, "turning a page moved speech")
    }

    // MARK: - Skips and Jumps from inside the Text (FR95)

    /// The skip asks for its own focus. With automatic following on, the
    /// page must not blur and focus the same paragraph again, either in
    /// this chapter or as the next one finishes loading.
    func testAutomaticFollowingDoesNotRepeatASkipsFocus() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter, sample.chapter])
        defer { host.takeDown() }
        host.following.movesVoiceOver = true
        host.coordinator.landingDelay = 0
        guard await host.load(place(0)) else { return }
        await moveVoiceOver(toBlock: 0, in: host)
        host.focusIsInView = true
        var landed = 0
        host.coordinator.pageTookFocus = { landed += 1 }

        for chapter in 0...1 {
            let next = place(sample.mark("second").lowerBound, chapter: chapter)
            await host.skip(to: next)
            let active = await focused(in: host)
            XCTAssertEqual(active, "b8")
            XCTAssertEqual(landed, chapter + 1, "the page took focus twice for one skip")

            // The next refresh of the same place must not move focus either.
            host.coordinator.show(next)
            _ = await focused(in: host)
            XCTAssertEqual(landed, chapter + 1)
        }
    }

    /// A skip made in the text brings it to the speech, and VoiceOver to the
    /// paragraph there, by page and by chapter, playing and paused; on that
    /// paragraph already, VoiceOver stays, and nothing is asked.
    func testASkipInTheTextTakesVoiceOverAlong() async throws {
        for (byPage, isPaused) in [(true, true), (true, false), (false, true), (false, false)] {
            let host = pagedHost()
            defer { host.takeDown() }
            let name = "by page: \(byPage), paused: \(isPaused)"
            if !byPage { host.pages = nil }
            host.isPaused = isPaused
            host.coordinator.landingDelay = 0
            guard await host.load(place(0)) else { return }
            await moveVoiceOver(toBlock: 0, in: host)
            host.focusIsInView = true

            // The chapter's second page, or its second paragraph.
            await host.skip(to: place(30, chapter: 2))
            XCTAssertEqual(host.coordinator.shown?.window, byPage ? 22..<39 : 0..<39, name)
            var active = await focused(in: host)
            XCTAssertEqual(active, byPage ? "b0" : "b1", name)
            XCTAssertEqual(host.focusRequests, 1, name)

            // Within the paragraph, and then back in the text shown.
            let loads = host.settled.count
            await host.skip(to: place(24, chapter: 2))
            XCTAssertEqual(host.focusRequests, 1, "VoiceOver was moved to the paragraph it was on, \(name)")
            XCTAssertEqual(host.settled.count, loads, name)
            await host.skip(to: place(0, chapter: 2))
            active = await focused(in: host)
            XCTAssertEqual(active, "b0", name)
            XCTAssertEqual(host.focusRequests, 2, name)
            XCTAssertEqual(host.settled.count, loads + (byPage ? 1 : 0), name)
        }
    }

    /// The iPhone tells the app that VoiceOver moved in the text, and never
    /// to which paragraph. The landing that comes with the page's own focus
    /// keeps that paragraph, so a skip inside it leaves VoiceOver alone. After
    /// a swipe the paragraph is unknown: the next skip takes VoiceOver to its
    /// own, though the page's focus never left it, and Play from VoiceOver's
    /// place has none to play.
    func testASwipeInTheTextLeavesVoiceOversParagraphUnknown() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        var told = 0
        let coordinator = host.coordinator
        coordinator.landingsAreTold = true
        // Longer than the test, so that only a landing ends the wait for it.
        (coordinator.landingDelay, coordinator.landingAfterFocus, coordinator.landingOnNewPage) = (0, 3_600, 3_600)
        host.following.playsFromVoiceOverPlace = true
        let spoken = sample.mark("second").lowerBound
        guard await host.load(place(spoken)) else { return }
        await moveVoiceOver(toBlock: 2, in: host)
        host.focusIsInView = true
        coordinator.voiceOverMovedInText()
        XCTAssertTrue(coordinator.playFromVoiceOverPlace(), "the landing on the page's focus lost the paragraph")

        await moveVoiceOver(toBlock: 8, in: host)
        coordinator.pageTookFocus = { told += 1 }
        coordinator.voiceOverMovedInText()
        XCTAssertEqual(coordinator.focusedBlock, 8)
        await host.skip(to: place(spoken + 3))
        XCTAssertEqual(host.focusRequests, 0, "a skip inside VoiceOver's paragraph moved it")

        coordinator.voiceOverMovedInText()
        XCTAssertNil(coordinator.focusedBlock)
        XCTAssertFalse(coordinator.playFromVoiceOverPlace())
        await host.skip(to: place(spoken))
        let active = await focused(in: host)
        XCTAssertEqual(active, "b8")
        XCTAssertEqual(host.focusRequests, 1)
        XCTAssertEqual(told, 1, "the paragraph kept the page's focus, so VoiceOver stays where the swipe took it")

        // On its way there VoiceOver went to a control, and came back to other words.
        coordinator.voiceOverLandedOutside()
        coordinator.voiceOverMovedInText()
        XCTAssertNil(coordinator.focusedBlock)
    }

    /// The iPhone doesn't tell of every swipe, so the paragraph VoiceOver was
    /// last known to be on may be one it has left. A skip inside that
    /// paragraph asks VoiceOver there while the book plays, and the page tells
    /// of its focus again (B286). Paused it asks nothing, and the sentence the
    /// skip came to is said at once.
    func testASkipInsideAParagraphAsksVoiceOverThereOnceMoreWhileTheBookPlays() async {
        for isPaused in [false, true] {
            let sample = Fixtures.sample()
            let host = FormattedTextHost(chapters: [sample.chapter])
            defer { host.takeDown() }
            let coordinator = host.coordinator, spoken = sample.mark("second").lowerBound
            var told = 0, said = 0
            (coordinator.landingsAreTold, coordinator.landingDelay, coordinator.landingAfterFocus) = (true, 0, 0)
            host.isPaused = isPaused
            guard await host.load(place(spoken)) else { return }
            await moveVoiceOver(toBlock: 8, in: host)
            host.focusIsInView = true
            // Until VoiceOver has landed on it, the page is new, and nothing is said besides.
            coordinator.voiceOverMovedInText()
            coordinator.pageTookFocus = { told += 1 }

            coordinator.commandMoved(to: place(spoken + 3))
            coordinator.sayIfVoiceOverStays = { said += 1 }
            let isOver = await host.wait { coordinator.sayIfVoiceOverStays == nil }
            XCTAssertTrue(isOver)
            XCTAssertEqual(told, isPaused ? 0 : 1, "paused: \(isPaused)")
            XCTAssertEqual(host.focusRequests, isPaused ? 0 : 1, "paused: \(isPaused)")
            XCTAssertEqual(said, 1, "paused: \(isPaused)")
            XCTAssertEqual(coordinator.focusedBlock, 8)
        }
    }

    /// A jump to a heading takes the Mac's VoiceOver there at once, and it
    /// reads the heading, so the app needs no words (B367): where the page
    /// shown has it, however quick the presses are, and on another page if no
    /// press came just before. A quick press that leads to another page waits
    /// for the end of its row, as every skip and all of the iPhone's moves do.
    func testAJumpToAHeadingLandsAtOnce() async {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter, sample.chapter])
        defer { host.takeDown() }
        let text = host.coordinator, heading = place(sample.mark("second").lowerBound)
        guard await host.load(place(0)) else { return }
        await moveVoiceOver(toBlock: 2, in: host)
        host.focusIsInView = true
        // What waits for the end of the presses never lands in this test.
        text.landingDelay = 3_600

        text.commandMoved(to: heading)
        XCTAssertFalse(text.isReadAtOnce, "a skip waits")
        text.commandMoved(to: heading, toHeading: true)
        XCTAssertTrue(text.isReadAtOnce)
        let isThere = await host.wait { text.focusedBlock == 8 }
        XCTAssertTrue(isThere)
        XCTAssertNil(text.landing)

        text.commandMoved(to: heading, toHeading: true)
        XCTAssertFalse(text.isReadAtOnce, "VoiceOver is there already and would say nothing")
        await text.landing?.value

        text.commandMoved(to: place(0, chapter: 1), toHeading: true)
        XCTAssertFalse(text.isReadAtOnce, "a quick press into another chapter waits")
        text.landingDelay = 0
        text.commandMoved(to: place(1, chapter: 1), toHeading: true)
        XCTAssertTrue(text.isReadAtOnce, "no press came just before")

        text.landingsAreTold = true
        text.commandMoved(to: heading, toHeading: true)
        XCTAssertFalse(text.isReadAtOnce, "the iPhone weighs the words of its moves itself")
        text.focusWentElsewhere()
    }

    /// A skip inside a paragraph that VoiceOver is on without the app's
    /// knowing it: VoiceOver has nowhere to land and says nothing, so what the
    /// skip left for it to read is said after all, once, and the paragraph is
    /// known from then on. Where VoiceOver lands, it reads, and nothing is
    /// said besides.
    func testWhatASkipLeftToVoiceOverIsSaidWhereItWasThereAlready() async throws {
        for lands in [false, true] {
            let sample = Fixtures.sample()
            let host = FormattedTextHost(chapters: [sample.chapter])
            defer { host.takeDown() }
            var said = 0
            let coordinator = host.coordinator
            coordinator.landingsAreTold = true
            (coordinator.landingDelay, coordinator.landingAfterFocus) = (0, lands ? 3_600 : 0)
            let spoken = sample.mark("second").lowerBound
            guard await host.load(place(spoken)) else { return }
            host.focusIsInView = true
            coordinator.sayIfVoiceOverStays = { XCTFail("the words of the skip before were kept") }

            coordinator.commandMoved(to: place(spoken + 3))
            XCTAssertTrue(coordinator.landsOnAnotherParagraph)
            coordinator.sayIfVoiceOverStays = { said += 1 }
            // A swipe before the landing: the landing still decides.
            coordinator.voiceOverMovedInText()
            let hasFocus = await host.wait { coordinator.focusedBlock == 8 }
            XCTAssertTrue(hasFocus)
            if lands { coordinator.voiceOverMovedInText() }
            let isOver = await host.wait { coordinator.sayIfVoiceOverStays == nil }
            XCTAssertTrue(isOver)
            XCTAssertEqual(said, lands ? 0 : 1, "VoiceOver landed: \(lands)")
            XCTAssertEqual(coordinator.focusedBlock, 8)
            XCTAssertFalse(coordinator.landsOnAnotherParagraph)
        }
    }

    /// The page's previous focus can be reported after a new skip, before
    /// that skip has even asked for focus. Only the new landing may decide
    /// whether the skip still needs to speak its sentence.
    func testALateLandingDoesNotTakeTheNextSkipsWords() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        let text = host.coordinator
        text.landingsAreTold = true
        (text.landingDelay, text.landingAfterFocus, text.landingOnNewPage) = (3_600, 3_600, 3_600)
        let spoken = sample.mark("second").lowerBound
        guard await host.load(place(spoken)) else { return }
        await moveVoiceOver(toBlock: 2, in: host)
        host.focusIsInView = true

        var said = 0
        text.commandMoved(to: place(spoken + 3))
        XCTAssertTrue(text.landsOnAnotherParagraph)
        text.sayIfVoiceOverStays = { said += 1 }
        text.voiceOverMovedInText()
        XCTAssertEqual(text.focusedBlock, 2)
        XCTAssertNotNil(text.sayIfVoiceOverStays)
        XCTAssertEqual(said, 0)

        // End the pause between presses. No landing is reported for the
        // second paragraph, so the app says its words once.
        (text.landingDelay, text.landingAfterFocus) = (0, 0)
        text.skipPressedAgain()
        let ended = await host.wait { text.focusedBlock == 8 && text.sayIfVoiceOverStays == nil }
        XCTAssertTrue(ended)
        XCTAssertEqual(said, 1)
    }

    /// A skip's words cannot be saved up for a later visit to the text.
    func testLeavingOrGivingAnotherFocusCommandDropsTheWaitingSentence() async throws {
        let host = FormattedTextHost(chapters: [Fixtures.sample().chapter])
        defer { host.takeDown() }
        let text = host.coordinator
        guard await host.load(place(0)) else { return }
        host.focusIsInView = true
        text.landingDelay = 0
        text.commandMoved(to: place(0))
        text.sayIfVoiceOverStays = { XCTFail("spoke after the listener left") }
        host.focusIsInView = false
        await text.landing?.value
        XCTAssertNil(text.sayIfVoiceOverStays)

        host.focusIsInView = true
        text.commandMoved(to: place(0))
        text.sayIfVoiceOverStays = { XCTFail("spoke after a different command took over") }
        text.focusLastOrSpokenBlock()
        XCTAssertNil(text.landing)
        XCTAssertNil(text.sayIfVoiceOverStays)
    }

    /// A command may also take over after WebKit gave the paragraph
    /// focus, while the iPhone is still waiting for VoiceOver to land.
    func testAFocusCommandAfterThePagesFocusForgetsTheSkipsWords() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        let text = host.coordinator
        text.landingsAreTold = true
        (text.landingDelay, text.landingAfterFocus, text.landingOnNewPage) = (0, 3_600, 3_600)
        guard await host.load(place(0)) else { return }
        await moveVoiceOver(toBlock: 0, in: host)
        host.focusIsInView = true
        text.voiceOverMovedInText()

        text.commandMoved(to: place(sample.mark("second").lowerBound))
        text.sayIfVoiceOverStays = { XCTFail("spoke the skip after a new focus command") }
        let arrived = await host.wait { text.focusedBlock == 8 }
        XCTAssertTrue(arrived)
        XCTAssertNil(text.landing)
        XCTAssertNotNil(text.sayIfVoiceOverStays, "the skip must keep its own sentence until VoiceOver lands")
        text.focusLastOrSpokenBlock()
        XCTAssertNil(text.sayIfVoiceOverStays)
    }

    /// A skip to another page: VoiceOver can't be on its paragraph already.
    /// However late it lands there, the landing is the one the app asked for,
    /// and the next one is the listener's own. What the skip left for
    /// VoiceOver to read is never said besides, told of a landing or not.
    func testVoiceOverMayLandLateOnAPageThatHasJustComeIn() async throws {
        for isTold in [true, false] {
            let host = pagedHost()
            defer { host.takeDown() }
            let coordinator = host.coordinator
            coordinator.landingsAreTold = true
            // Any landing is late for a page VoiceOver knows.
            (coordinator.landingDelay, coordinator.landingAfterFocus) = (0, 0)
            coordinator.landingOnNewPage = isTold ? 3_600 : 0
            guard await host.load(place(0)) else { return }
            await moveVoiceOver(toBlock: 0, in: host)
            host.focusIsInView = true
            coordinator.voiceOverMovedInText()

            coordinator.commandMoved(to: place(30, chapter: 2))
            coordinator.sayIfVoiceOverStays = { XCTFail("said besides VoiceOver's own reading, told: \(isTold)") }
            let hasFocus = await host.wait { coordinator.shown?.window == 22..<39 && coordinator.focusedBlock == 0 }
            XCTAssertTrue(hasFocus)
            XCTAssertNil(coordinator.sayIfVoiceOverStays)
            // Time enough for a wait of no length to end.
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertEqual(coordinator.focusedBlock, 0)
            guard isTold else { continue }
            coordinator.voiceOverMovedInText()
            XCTAssertEqual(coordinator.focusedBlock, 0, "the late landing was taken for the listener's")
            coordinator.voiceOverMovedInText()
            XCTAssertNil(coordinator.focusedBlock, "the listener's swipe was taken for the landing")
        }
    }

    /// With Play from VoiceOver's place on, the iPhone's plain paragraphs are
    /// VoiceOver's own elements, so that a swipe onto one gives it the page's
    /// focus. A heading, a picture, and a paragraph with a page break in it
    /// keep what they are to VoiceOver, as does every paragraph with the
    /// setting off, and on the Mac, whose VoiceOver moves the keyboard focus.
    func testPlainParagraphsTellOfSwipesOnlyWithPlayFromVoiceOversPlaceOn() async throws {
        for landingsAreTold in [true, false] {
            let sample = Fixtures.sample()
            let host = FormattedTextHost(chapters: [sample.chapter])
            defer { host.takeDown() }
            host.coordinator.landingsAreTold = landingsAreTold
            host.following.playsFromVoiceOverPlace = true
            guard await host.load(place(0)) else { return }

            /// The ids of the paragraphs with the role that makes them one element.
            func telling() async -> [String]? {
                await host.script("return Array.from(document.querySelectorAll('[role=text]'), (element) => element.id)") as? [String]
            }
            var found = await telling()
            XCTAssertEqual(found, landingsAreTold ? ["b1", "b2", "b5", "b7", "b8"] : [])
            host.following.playsFromVoiceOverPlace = false
            host.coordinator.settingsChanged()
            found = await telling()
            XCTAssertEqual(found, [])
        }
    }

    /// Several skips right after each other make one landing, at the last
    /// one's place. The pages between are not shown, not even with Move
    /// VoiceOver to the spoken paragraph on, as the reader tells of each.
    func testQuickSkipsMakeOneLanding() async throws {
        for movesVoiceOver in [false, true] {
            let host = pagedHost()
            defer { host.takeDown() }
            host.following.movesVoiceOver = movesVoiceOver
            guard await host.load(place(0)) else { return }
            await moveVoiceOver(toBlock: 0, in: host)
            host.focusIsInView = true
            let loads = host.settled.count
            // Held, so that the reader's refreshes come before it.
            host.coordinator.landingDelay = 3_600
            for next in [place(30), place(3, chapter: 2)] {
                let before = host.coordinator.landing
                host.coordinator.commandMoved(to: next)
                XCTAssertNotEqual(before?.isCancelled, false, "the press before still lands by itself")
                XCTAssertTrue(host.coordinator.landsOnAnotherParagraph)
                host.coordinator.show(next)
            }
            XCTAssertTrue(host.coordinator.isReady, "a page was shown before the presses had ended")
            host.coordinator.landingDelay = 0
            host.coordinator.skipPressedAgain()
            await host.skip(to: place(30, chapter: 2))
            XCTAssertEqual(host.settled.count, loads + 1, "Move VoiceOver on: \(movesVoiceOver)")
            XCTAssertEqual(host.focusRequests, 1)
            XCTAssertEqual(host.coordinator.shown?.window, 22..<39)
        }
        XCTAssertGreaterThan(
            FormattedTextFollowPolicy.landingDelay, ReaderViewModel.skipDebounceWindow,
            "skips as quick as the keys take them land one by one"
        )
    }

    /// A new skip can arrive while the page requested by the previous
    /// command is loading. The old page must neither take focus nor end
    /// the wait for the new skip. Moving to another control still wins.
    func testALoadingPageCannotCancelANewerSkip() async throws {
        for leaves in [false, true] {
            let host = pagedHost()
            defer { host.takeDown() }
            guard await host.load(place(0)) else { return }
            let text = host.coordinator
            host.focusIsInView = true
            text.goToSpokenPassage(at: place(3, chapter: 2))
            XCTAssertTrue(text.owesFocus)

            // The old page gives up the keyboard. No other view has it.
            host.focusIsInView = false
            text.landingDelay = 3_600
            text.commandMoved(to: place(30, chapter: 2))
            let loaded = await host.wait { host.settled.count >= 2 }
            XCTAssertTrue(loaded)
            XCTAssertEqual(text.shown?.window, 0..<22)
            XCTAssertEqual(host.focusRequests, 0)
            XCTAssertNotNil(text.landing)

            if leaves { host.keyboardHolderElsewhere = ObjectIdentifier(host.window) }
            text.landingDelay = 0
            text.skipPressedAgain()
            let ended = await host.wait { text.landing == nil && text.isReady }
            XCTAssertTrue(ended)
            XCTAssertEqual(text.shown?.window, leaves ? 0..<22 : 22..<39)
            XCTAssertEqual(host.focusRequests, leaves ? 0 : 1)
            XCTAssertFalse(text.owesFocus)
        }
    }

    /// VoiceOver outside the text is never brought in: not by a skip pressed
    /// on a button while the keyboard is still in the text, and not when it
    /// leaves the text before the landing.
    func testASkipNeverBringsVoiceOverIntoTheText() async throws {
        let host = pagedHost()
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        host.coordinator.commandMoved(to: place(30, chapter: 2))
        XCTAssertNil(host.coordinator.landing, "VoiceOver was outside")
        host.focusIsInView = true
        host.voiceOverIsElsewhere = true
        host.coordinator.commandMoved(to: place(30, chapter: 2))
        XCTAssertNil(host.coordinator.landing, "VoiceOver was on a control, and only the keyboard in the text")
        host.voiceOverIsElsewhere = false

        host.coordinator.landingDelay = 0
        host.coordinator.commandMoved(to: place(30, chapter: 2))
        host.focusIsInView = false
        var ended = await host.wait { host.coordinator.landing == nil }
        XCTAssertTrue(ended)
        XCTAssertEqual(host.focusRequests, 0, "VoiceOver was fetched back")

        host.focusIsInView = true
        host.coordinator.commandMoved(to: place(30, chapter: 2))
        host.coordinator.focusWentElsewhere()
        XCTAssertNil(host.coordinator.landing)
        ended = host.coordinator.shown?.chapterIndex == 0
        XCTAssertTrue(ended, "the text went on without VoiceOver")
    }

    /// As the old page gives way under VoiceOver, or a sheet closes, the
    /// iPhone puts VoiceOver on a control by itself. That one landing leaves
    /// the focus that is owed. Any other is the listener's own move, and drops
    /// it (B57): a second, one while the old page is still there, or one with
    /// VoiceOver outside the text when the command came.
    func testTheSystemsOwnLandingLeavesTheFocusOwed() async throws {
        for (isInText, sheetCloses, landings, isEarly, arrives, what) in [
            (true, false, 1, false, true, "the page went"), (true, false, 2, false, false, "the page went, then the listener"),
            (true, false, 1, true, false, "the listener, before the page went"), (false, false, 1, false, false, "VoiceOver was outside"),
            (false, true, 1, true, true, "a sheet closed"), (false, true, 2, true, false, "a sheet closed, then the listener went"),
        ] {
            let host = pagedHost()
            defer { host.takeDown() }
            guard await host.load(place(0)) else { return }
            let watcher = PageWatcher(of: host.coordinator)
            host.focusIsInView = isInText
            /// The landings outside, at the time the case has them.
            let land = { for _ in 0..<landings { host.coordinator.voiceOverLandedOutside() } }
            if !isEarly { watcher.pageCameIn = land }

            host.coordinator.goToSpokenPassage(at: place(30, chapter: 2), asASheetCloses: sheetCloses)
            XCTAssertTrue(host.coordinator.owesFocus, what)
            if isEarly { land() }
            let settled = await host.wait { host.settled.count == 2 }
            XCTAssertTrue(settled, "\(what): the page never settled")
            XCTAssertEqual(host.focusRequests, arrives ? 1 : 0, what)
        }
    }

    /// Stands before a coordinator as its web view's delegate, and tells when
    /// a page's document has taken the old one's place. Everything else goes
    /// to the coordinator.
    private final class PageWatcher: NSObject, WKNavigationDelegate {
        private let coordinator: FormattedTextCoordinator
        /// Called as the document of a load is in, before it is ready.
        var pageCameIn: () -> Void = {}

        init(of coordinator: FormattedTextCoordinator) {
            self.coordinator = coordinator
            super.init()
            coordinator.webView.navigationDelegate = self
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            coordinator.webView(webView, didCommit: navigation)
            pageCameIn()
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || coordinator.responds(to: selector)
        }

        override func forwardingTarget(for selector: Selector!) -> Any? { coordinator }
    }

    /// Choosing another amount shows it at once: around the paragraph
    /// VoiceOver is on while it is in the text, and around the speech while
    /// it is not. No focus moves.
    func testChoosingHowMuchShowsKeepsThePlace() async throws {
        let host = pagedHost()
        defer { host.takeDown() }
        let pages = host.pages
        host.pages = nil
        guard await host.load(place(3, chapter: 2)) else { return }
        XCTAssertEqual(host.coordinator.shown?.window, 0..<39)

        /// Makes the choice and waits for its page.
        func choose(_ chosen: BookPages?) async -> Range<Int>? {
            let before = host.settled.count
            host.pages = chosen
            host.coordinator.scopeChanged()
            let settled = await host.wait { host.settled.count > before }
            XCTAssertTrue(settled, "the choice loaded nothing")
            return host.coordinator.shown?.window
        }
        // VoiceOver is on the chapter's second paragraph, speech in its first.
        await moveVoiceOver(toBlock: 1, in: host)
        host.focusIsInView = true
        var window = await choose(pages)
        XCTAssertEqual(window, 22..<39, "the page of VoiceOver's paragraph is not the one shown")
        // Back to chapters, then to pages with VoiceOver elsewhere.
        window = await choose(nil)
        XCTAssertEqual(window, 0..<39)
        host.focusIsInView = false
        window = await choose(pages)
        XCTAssertEqual(window, 0..<22, "the page of the speech is not the one shown")
        XCTAssertEqual(host.focusRequests, 0)
    }

    /// A book read again may have other pages, or none any more, with the
    /// same words. The text then shows what is there now, without waiting for
    /// speech to move, but not under VoiceOver. A chapter's text that stayed
    /// as it was still loads nothing.
    func testABookReadAgainShowsItsNewPages() async throws {
        let host = pagedHost()
        defer { host.takeDown() }
        guard await host.load(place(3)) else { return }

        /// Gives the book `pages`, tells the coordinator of its new content,
        /// and returns the window shown once `loads` pages have loaded.
        func readAgain(_ pages: BookPages?, loads: Int) async -> Range<Int>? {
            host.pages = pages
            host.coordinator.contentChanged()
            let settled = await host.wait { host.settled.count == loads }
            XCTAssertTrue(settled, "the pages the book has now did not show")
            return host.coordinator.shown?.window
        }
        var window = await readAgain(BookPages(breaks: [PageBreak(label: "2", chapterIndex: 0, characterOffset: 25)]), loads: 2)
        XCTAssertEqual(window, 0..<25)
        host.focusIsInView = true
        window = await readAgain(nil, loads: 2)
        XCTAssertEqual(window, 0..<25, "the page changed under VoiceOver")
        host.focusIsInView = false
        window = await readAgain(nil, loads: 3)
        XCTAssertEqual(window, 0..<host.chapters[0].text.utf16Length)

        // The same text and the same pages: nothing loads. The next load, of
        // another chapter, is the fourth.
        host.coordinator.contentChanged()
        guard await host.load(place(0, chapter: 2)) else { return }
        XCTAssertEqual(host.settled.count, 4, "a book read again with the same words and pages loaded its chapter again")
    }

    /// A text that changes under a listener who reads elsewhere than speech
    /// is, as by Edit Text, shows anew in the chapter they read. It used to go
    /// to the speech's chapter, and still does for one outside the text.
    func testAChangedTextStaysInTheChapterTheListenerReads() async throws {
        let host = pagedHost()
        defer { host.takeDown() }
        host.pages = nil
        guard await host.load(place(3, chapter: 2)) else { return }
        await moveVoiceOver(toBlock: 1, in: host)
        host.focusIsInView = true
        // Speech goes to another chapter, and leaves the listener here.
        host.coordinator.show(place(3))
        for (isInText, chapter) in [(true, 2), (false, 0)] {
            host.focusIsInView = isInText
            let before = host.settled.count
            host.chapters[2].text += " It was late."
            host.coordinator.contentChanged()
            let settled = await host.wait { host.settled.count > before }
            XCTAssertTrue(settled, "the changed text did not show")
            XCTAssertEqual(host.coordinator.shown?.chapterIndex, chapter, "in the text: \(isInText)")
        }
        XCTAssertEqual(host.focusRequests, 0)
    }

    /// The part the person asked for is held as their own scroll is: under
    /// focus, and for five seconds without it, speech elsewhere loads
    /// nothing and paints nothing; after that the view goes back to the
    /// speech.
    func testAPartIsHeldLikeAScrollThenTheViewGoesBackToTheSpeech() async throws {
        let chapter = longChapter()
        let host = FormattedTextHost(chapters: [chapter])
        defer { host.takeDown() }
        let start = Date()
        host.coordinator.now = { start }
        guard await host.load(place(100)) else { return }
        let first = try XCTUnwrap(host.coordinator.shown?.window)
        let loaded = await press(FormattedTextScript.nextPartID, in: host)
        XCTAssertTrue(loaded, "Next part loaded nothing")
        let part = try XCTUnwrap(host.coordinator.shown?.window)
        let loads = host.settled.count

        // Under focus, however long after.
        host.focusIsInView = true
        host.coordinator.now = { start.addingTimeInterval(60) }
        host.coordinator.show(place(130))
        var state = await host.coordinator.scriptState()
        XCTAssertEqual(host.coordinator.shown?.window, part, "the part was left under focus")
        XCTAssertEqual(state["currentBlocks"] as? [String], [], "speech in another part was painted on this one")

        // Without focus, in the seconds after the press.
        host.focusIsInView = false
        host.coordinator.now = { start.addingTimeInterval(4) }
        host.coordinator.show(place(160))
        state = await host.coordinator.scriptState()
        XCTAssertEqual(host.settled.count, loads, "the part was left within five seconds of the press")
        XCTAssertEqual(host.coordinator.shown?.window, part)

        // Later the view goes back to the speech.
        host.coordinator.now = { start.addingTimeInterval(6) }
        host.coordinator.show(place(190))
        let returned = await host.wait { host.settled.count > loads }
        XCTAssertTrue(returned, "the view never went back to the speech")
        XCTAssertEqual(host.coordinator.shown?.window, first)
    }

    /// With Move VoiceOver to the spoken paragraph on, a part the person
    /// reads while the book is paused is still left alone: a refresh that
    /// brings the same place again moves nothing. Once speech itself moves,
    /// the view goes back to it, and VoiceOver with it.
    func testAPausedBookLeavesAPartAloneEvenWhenVoiceOverMovesWithTheSpeech() async throws {
        let chapter = longChapter()
        let host = FormattedTextHost(chapters: [chapter])
        defer { host.takeDown() }
        let start = Date()
        host.coordinator.now = { start }
        host.following.movesVoiceOver = true
        guard await host.load(place(100)) else { return }
        let first = try XCTUnwrap(host.coordinator.shown?.window)
        let loaded = await press(FormattedTextScript.nextPartID, in: host)
        XCTAssertTrue(loaded, "Next part loaded nothing")
        let part = try XCTUnwrap(host.coordinator.shown?.window)
        let loads = host.settled.count

        // Long after the press, VoiceOver still in the part, the book paused.
        host.focusIsInView = true
        host.coordinator.now = { start.addingTimeInterval(60) }
        host.coordinator.show(place(100))
        _ = await host.coordinator.scriptState()
        XCTAssertEqual(host.settled.count, loads, "a refresh of a paused book took the person out of the part")
        XCTAssertEqual(host.coordinator.shown?.window, part)

        // The book plays on: the view, and VoiceOver, go with the speech.
        host.coordinator.show(place(130))
        let returned = await host.wait { host.settled.count > loads }
        XCTAssertTrue(returned, "the view never went back to the speech")
        XCTAssertEqual(host.coordinator.shown?.window, first)
        let spoken = try XCTUnwrap(host.coordinator.chapter?.blockIndex(at: 130))
        let active = await focused(in: host)
        XCTAssertEqual(active, "b\(spoken)", "VoiceOver did not land on the spoken paragraph")
    }

    /// Focus owed to a part's paragraph is dropped, like any focus that
    /// waits for a page, when the person moved elsewhere before the part
    /// loaded (B57).
    func testAPartsFocusIsDroppedWhenThePersonMovedElsewhere() async throws {
        let host = FormattedTextHost(chapters: [longChapter()])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        // The part's page waits at the gate, which stands where the content
        // rules are asked for, before anything reaches WebKit.
        let gate = LoadGate()
        host.coordinator.ruleList = {
            while !gate.isOpen { try? await Task.sleep(nanoseconds: 5_000_000) }
            return await FormattedTextLockdown.ruleList.value
        }
        let before = host.settled.count
        await host.script("document.getElementById(id).click()", ["id": FormattedTextScript.nextPartID])
        let owed = await host.wait { host.coordinator.owesFocus }
        XCTAssertTrue(owed, "Next part asked for no focus on its part")
        host.coordinator.focusWentElsewhere()
        gate.isOpen = true
        let settled = await host.wait { host.settled.count > before }
        XCTAssertTrue(settled, "Next part loaded nothing")
        let active = await focused(in: host)
        XCTAssertEqual(active, "", "the part took focus though the person had moved elsewhere")
        XCTAssertEqual(host.focusRequests, 0)
    }
}
