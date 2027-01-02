import AppKit
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// The formatted Book content's page and script in a hosted `WKWebView`
/// (FR78), driven through the coordinator with made-up places: the page's
/// contract (block texts, `aria-current` on one block while the book rests
/// and on none while it plays, the highlights' text, no live region, no
/// change to the document but `aria-current`'s), the follow rules as the
/// page shows them, activation, and a map that does not fit. No reader is
/// made, and nothing speaks.
@MainActor
final class FormattedTextScriptTests: XCTestCase {
    private typealias Fixtures = FormattedTextFixtures

    /// The first string of `state`'s list `key`, or "" when it has none.
    private func first(_ key: String, of state: [String: Any]) -> String {
        (state[key] as? [String])?.first ?? ""
    }

    /// A place in chapter 0.
    private func place(_ offset: Int, chapter: Int = 0) -> ReaderSpokenPlace {
        ReaderSpokenPlace(chapterIndex: chapter, offset: offset)
    }

    // MARK: - The Contract

    /// Export reads the selected words from the displayed document,
    /// without changing the selection or taking the surrounding heading.
    func testExportTakesOnlyTheFormattedSelection() async throws {
        let host = FormattedTextHost(chapters: [Fixtures.sample().chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        let view = host.coordinator.webView
        let script = """
        const nodes = document.createTreeWalker(document.querySelector('h1'), NodeFilter.SHOW_TEXT);
        for (let node = nodes.nextNode(); node; node = nodes.nextNode()) {
            const start = node.data.indexOf('One');
            if (start < 0) continue;
            window.getSelection().setBaseAndExtent(node, start, node, start + 3);
            return true;
        }
        return false;
        """
        let selected = try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world)
        XCTAssertEqual(selected as? Bool, true)
        var replies: [String?] = []
        host.coordinator.selectedTextForExport { replies.append($0) }
        let received = await host.wait { replies.count == 1 }
        XCTAssertTrue(received)
        XCTAssertEqual(replies, ["One"])
        let stillSelected = try await view.callAsyncJavaScript(
            "const s = window.getSelection(); const text = s.toString(); s.removeAllRanges(); return text",
            arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world
        )
        XCTAssertEqual(stillSelected as? String, "One")
        host.coordinator.selectedTextForExport { replies.append($0) }
        let cleared = await host.wait { replies.count == 2 }
        XCTAssertTrue(cleared)
        XCTAssertEqual(replies, ["One", nil])
    }

    /// Once WebKit has parsed the document, each block's text is the
    /// reading text at its offsets (a paragraph longer than one text node
    /// among them), each block has its element, and there is no live region.
    func testThePageHoldsEachBlocksReadingText() async throws {
        let sample = Fixtures.sample(longParagraph: true)
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        XCTAssertEqual(host.settled, [true])
        XCTAssertNil(host.coordinator.problem)
        XCTAssertTrue(host.coordinator.isReady)
        let written = try XCTUnwrap(host.coordinator.chapter)
        let state = await host.coordinator.scriptState(full: true)
        let texts = state["texts"] as? [String] ?? []
        XCTAssertEqual(texts.count, written.blocks.count)
        for (index, block) in written.blocks.enumerated() where index < texts.count {
            XCTAssertTrue(
                Fixtures.sameUnits(texts[index], Fixtures.pageText(sample.chapter.text, block.range)),
                "block \(index) at \(block.range) does not hold the reading text there"
            )
        }
        XCTAssertEqual(state["tags"] as? [String], ["h1", "p", "p", "figure", "p", "p", "h2", "p", "p", "p"])
        XCTAssertEqual(state["starts"] as? [Int], written.blocks.map(\.range.lowerBound))
        XCTAssertEqual(state["live"] as? Int, 0)
        XCTAssertEqual(state["blocks"] as? Int, written.blocks.count)
    }

    /// As the place moves (the host's book is paused, as after Go To), the
    /// sentence and the word are painted where the reading text has them,
    /// `aria-current` is on exactly one block, the block that holds the
    /// place, and the document changes in no other way: no node, no other
    /// attribute, no live region. While the book plays no block has it (The
    /// Paragraph Marked as Current, below).
    func testSpeechMovesTheHighlightsAndAriaCurrentAndNothingElse() async throws {
        let sample = Fixtures.sample(longParagraph: true)
        let text = sample.chapter.text
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        let paints = (await host.coordinator.scriptState())["paints"] as? Bool ?? false

        // Each step: where speech is, the sentence and the word painted there, and the spoken block.
        let longSentence = sample.mark("longStart").lowerBound..<sample.mark("longEnd").lowerBound
        let steps: [(place: Int, sentence: Range<Int>, word: String, block: String)] = [
            (sample.mark("second").lowerBound + 3, sample.mark("second"), "Second", "b9"),
            (sample.mark("emoji").lowerBound, sample.mark("emoji"), "An", "b1"),
            (sample.mark("needle").lowerBound + 2, longSentence, "Needle", "b8"),
            (sample.mark("rtl").lowerBound, sample.mark("rtl"), "\u{5E9}\u{5DC}\u{5D5}\u{5DD}", "b2"),
            (sample.mark("h1").lowerBound + 8, sample.mark("h1"), "One", "b0"),
        ]
        for step in steps {
            host.coordinator.show(place(step.place))
            let state = await host.coordinator.scriptState()
            XCTAssertEqual(state["currentBlocks"] as? [String], [step.block], "at \(step.place)")
            if paints {
                XCTAssertTrue(
                    Fixtures.sameUnits(first("sentence", of: state), Fixtures.pageText(text, step.sentence)),
                    "the sentence at \(step.place) is painted as “\(first("sentence", of: state).prefix(60))”"
                )
                XCTAssertTrue(Fixtures.sameUnits(first("word", of: state), step.word), "the word at \(step.place) is “\(first("word", of: state))”")
            }
        }

        // A place past the text paints nothing and leaves no block marked.
        host.coordinator.show(place(text.utf16Length))
        // A turn for the page's observer to report the last change.
        try await Task.sleep(nanoseconds: 100_000_000)
        let last = await host.coordinator.scriptState()
        XCTAssertEqual(last["currentBlocks"] as? [String], [])
        XCTAssertEqual(last["sentence"] as? [String], [])
        XCTAssertEqual(last["word"] as? [String], [])
        XCTAssertEqual(last["otherChanges"] as? Int, 0, "speech changed the document beyond aria-current")
        XCTAssertGreaterThanOrEqual(last["currentChanges"] as? Int ?? 0, steps.count)
        XCTAssertEqual(last["live"] as? Int, 0)
    }

    // MARK: - The Paragraph Marked as Current

    /// The page's state once its observer has had a turn to count the last
    /// change.
    private func settledState(of host: FormattedTextHost) async throws -> [String: Any] {
        try await Task.sleep(nanoseconds: 100_000_000)
        return await host.coordinator.scriptState()
    }

    /// Question 83's answer a (B58). While the book plays, the highlights go
    /// with the speech and no block is marked, so `aria-current` never
    /// changes and the iPhone's VoiceOver has no "Current location" to say.
    /// The pause marks the block speech stopped in, though the reader's
    /// refresh at the pause brings the same place; another refresh changes
    /// nothing; Play takes the mark away; and a place moved to while the
    /// book is paused, as by Go To, takes the mark with it.
    func testTheSpokenParagraphIsMarkedOnlyWhileTheBookRests() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        host.isPaused = false
        guard await host.load(place(sample.mark("p1").lowerBound)) else { return }
        let paints = (await host.coordinator.scriptState())["paints"] as? Bool ?? false

        // Playing: speech goes through four more paragraphs, each painted and none marked.
        for name in ["rtl", "afterPicture", "body", "last"] {
            host.coordinator.show(place(sample.mark(name).lowerBound))
            let state = await host.coordinator.scriptState()
            XCTAssertEqual(state["currentBlocks"] as? [String], [], "a block was marked while the book played, at \(name)")
            if paints {
                XCTAssertFalse(first("sentence", of: state).isEmpty, "the sentence was not painted while the book played, at \(name)")
                XCTAssertFalse(first("word", of: state).isEmpty, "the word was not painted while the book played, at \(name)")
            }
        }
        let played = try await settledState(of: host)
        XCTAssertEqual(played["currentChanges"] as? Int, 0, "aria-current changed while the book played")
        XCTAssertEqual(played["otherChanges"] as? Int, 0)

        // Paused: the reader's refresh at the pause brings the place speech stopped at.
        host.isPaused = true
        host.coordinator.show(place(sample.mark("last").lowerBound))
        let paused = try await settledState(of: host)
        XCTAssertEqual(paused["currentBlocks"] as? [String], ["b8"], "the pause did not mark the paragraph speech stopped in")
        XCTAssertEqual(paused["currentChanges"] as? Int, 1)
        host.coordinator.show(place(sample.mark("last").lowerBound))
        let refreshed = try await settledState(of: host)
        XCTAssertEqual(refreshed["currentChanges"] as? Int, 1, "a refresh of the paused book changed the mark")

        // Played again: the mark goes, and the highlights go on.
        host.isPaused = false
        host.coordinator.show(place(sample.mark("second").lowerBound))
        let playingAgain = try await settledState(of: host)
        XCTAssertEqual(playingAgain["currentBlocks"] as? [String], [], "the mark stayed as the book played again")
        XCTAssertEqual(playingAgain["currentChanges"] as? Int, 2)
        if paints {
            XCTAssertEqual(first("sentence", of: playingAgain), "Second sentence here.")
        }

        // Paused there, then moved to the chapter's heading: the mark goes with the place.
        host.isPaused = true
        host.coordinator.show(place(sample.mark("second").lowerBound))
        host.coordinator.show(place(sample.mark("h1").lowerBound))
        let moved = try await settledState(of: host)
        XCTAssertEqual(moved["currentBlocks"] as? [String], ["b0"])
        XCTAssertEqual(moved["otherChanges"] as? Int, 0, "the mark changed the document beyond aria-current")
        XCTAssertEqual(moved["live"] as? Int, 0)
    }

    /// A book Where Am I? paused as it played plays on as the announcement
    /// ends, so its paragraph is left unmarked, and VoiceOver does not talk
    /// over the announcement. Play / Pause pressed during it leaves the book
    /// paused for good with no new place from the reader: `restingChanged()`,
    /// which the reader's Where Am I? state calls, marks the paragraph then,
    /// and asked again with nothing changed, changes nothing.
    func testABookWhereAmIPausedIsMarkedOnlyOnceItIsLeftPaused() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        host.isPaused = false
        let stop = place(sample.mark("body").lowerBound)
        guard await host.load(stop) else { return }

        // The announcement begins and pauses the book; the reader's refresh at the pause brings its place.
        host.isPaused = true
        host.willPlayOn = true
        host.coordinator.restingChanged()
        host.coordinator.show(stop)
        let held = await host.coordinator.scriptState()
        XCTAssertEqual(held["currentBlocks"] as? [String], [], "marked while Where Am I? holds the book it paused")

        // Play / Pause ends the announcement, and the book stays paused.
        host.willPlayOn = false
        host.coordinator.restingChanged()
        let left = await host.coordinator.scriptState()
        XCTAssertEqual(left["currentBlocks"] as? [String], ["b7"], "the book left paused was not marked")
        host.coordinator.restingChanged()
        let askedAgain = try await settledState(of: host)
        XCTAssertEqual(askedAgain["currentChanges"] as? Int, 1, "asked again, the page changed")
    }

    // MARK: - Holding Still

    /// With focus in the view, speech in another chapter loads nothing and
    /// paints nothing on the page that stays; once focus is out, the next
    /// place loads the chapter being spoken.
    func testFocusInTheViewKeepsThePageAndLeavingItCatchesUp() async throws {
        let sample = Fixtures.sample()
        let next = Chapter(title: "Two", text: "Another chapter. It has two sentences.")
        let host = FormattedTextHost(chapters: [sample.chapter, next])
        defer { host.takeDown() }
        guard await host.load(place(sample.mark("second").lowerBound)) else { return }

        host.focusIsInView = true
        host.coordinator.show(place(3, chapter: 1))
        let held = await host.coordinator.scriptState(full: true)
        XCTAssertEqual(host.settled.count, 1, "the page loaded again under focus")
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 0)
        XCTAssertEqual((held["texts"] as? [String])?.first, "Chapter One")
        XCTAssertEqual(held["currentBlocks"] as? [String], [])
        XCTAssertEqual(held["sentence"] as? [String], [])

        host.focusIsInView = false
        guard await host.load(place(20, chapter: 1)) else { return }
        let caughtUp = await host.coordinator.scriptState(full: true)
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1)
        XCTAssertEqual(caughtUp["texts"] as? [String], [next.text])
        XCTAssertEqual(caughtUp["currentBlocks"] as? [String], ["b0"])
    }

    /// VoiceOver arrived on a heading during the load without moving
    /// keyboard focus. Both the first paint and the next leave it there.
    func testTheFirstPaintKeepsThePageUnderVoiceOverStill() async throws {
        let sample = Fixtures.sample(longParagraph: true)
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        host.coordinator.voiceOverIsInView = { true }
        let offset = sample.mark("second").lowerBound
        guard await host.load(place(offset)) else { return }
        for word in [offset, offset + 7] {
            host.coordinator.show(place(word))
            let state = await host.coordinator.scriptState()
            XCTAssertEqual((state["scrollY"] as? NSNumber)?.doubleValue ?? -2, 0, accuracy: 1)
        }
    }

    /// A page's first paint scrolls to the sentence when free. The view
    /// scrolls to speech only with focus outside it, and not within five
    /// seconds of the person's own scroll.
    func testTheViewScrollsOnlyWhenItMayMove() async throws {
        let sample = Fixtures.sample(longParagraph: true)
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        var now = Date(timeIntervalSinceReferenceDate: 1_000)
        host.coordinator.now = { now }
        guard await host.load(place(sample.mark("second").lowerBound)) else { return }
        /// How far down the page is scrolled.
        func scrollY() async -> Double {
            ((await host.coordinator.scriptState())["scrollY"] as? NSNumber)?.doubleValue ?? -1
        }
        let atTheEnd = await scrollY()
        XCTAssertGreaterThan(atTheEnd, 1_000, "the first paint did not scroll down to the last paragraph")

        // Under focus the highlight moves to the chapter's start and the view stays.
        host.focusIsInView = true
        host.coordinator.show(place(sample.mark("h1").lowerBound))
        let underFocus = await host.coordinator.scriptState()
        XCTAssertEqual((underFocus["scrollY"] as? NSNumber)?.doubleValue ?? -1, atTheEnd, accuracy: 1)
        XCTAssertEqual(underFocus["currentBlocks"] as? [String], ["b0"])

        // Focus out: the next word scrolls up to it.
        host.focusIsInView = false
        host.coordinator.show(place(sample.mark("h1").lowerBound + 8))
        let atTheStart = await scrollY()
        XCTAssertLessThan(atTheStart, 200)

        // The person scrolls: past the script's own-scroll moment, a scroll is theirs.
        try await Task.sleep(nanoseconds: 500_000_000)
        _ = try? await host.coordinator.webView.callAsyncJavaScript(
            "window.scrollBy(0, 400)", arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world
        )
        let heard = await host.wait(5) { host.coordinator.lastScroll != nil }
        XCTAssertTrue(heard, "the page did not report the scroll")
        let scrolled = await scrollY()
        host.coordinator.show(place(sample.mark("second").lowerBound))
        let afterTheirScroll = await scrollY()
        XCTAssertEqual(afterTheirScroll, scrolled, accuracy: 1, "the view scrolled within five seconds of the person's scroll")

        // Six seconds on, it follows again.
        now = now.addingTimeInterval(6)
        host.coordinator.show(place(sample.mark("second").lowerBound + 7))
        let following = await scrollY()
        XCTAssertGreaterThan(following, 1_000)
    }

    /// A sentence the view has no room for is followed word by word, whether
    /// or not the word is highlighted, and a page of vertical lines, as a
    /// Japanese novel's, sideways.
    func testTheWordBeingSpokenIsInViewInALongSentenceAndInVerticalLines() async throws {
        let sentence = (0..<1_500).map { "word\($0)" }.joined(separator: " ")
        let chapter = Chapter(title: "One", text: "A short one.\n\n\(sentence)\n\nThe end.")
        for (lines, highlightsEachWord) in [("horizontal-tb", true), ("horizontal-tb", false), ("vertical-rl", true), ("vertical-lr", true)] {
            let host = FormattedTextHost(chapters: [chapter])
            defer { host.takeDown() }
            host.following.highlightsEachWord = highlightsEachWord
            // Six seconds a step, so that no scroll holds the view.
            var now = Date(timeIntervalSinceReferenceDate: 1_000)
            host.coordinator.now = { now }
            guard await host.load(place(0)) else { return }
            _ = await host.script("document.documentElement.style.writingMode = lines", ["lines": lines])
            for (block, word) in [(1, "word0"), (1, "word750"), (1, "word1499"), (2, "end"), (0, "short")] {
                now = now.addingTimeInterval(6)
                host.coordinator.show(place((chapter.text as NSString).range(of: word).location))
                let isInView = await host.script("""
                const text = document.getElementById('b' + block).firstChild;
                const range = document.createRange();
                range.setStart(text, text.data.indexOf(word));
                range.setEnd(text, text.data.indexOf(word) + word.length);
                const box = range.getBoundingClientRect();
                return box.top >= -1 && box.left >= -1 && box.bottom <= innerHeight + 1 && box.right <= innerWidth + 1;
                """, ["block": block, "word": word])
                XCTAssertEqual(isInView as? Bool, true, "\(word) in \(lines), highlighted: \(highlightsEachWord)")
            }
        }
    }

    /// The first line has no room above it to stand clear of the view's
    /// edge. Asked for again at each word, that step passed for a scroll of
    /// the script's, and the person's own went unheard while it was spoken.
    func testThePersonsScrollIsHeardWhileTheFirstLineIsSpoken() async throws {
        let sample = Fixtures.sample(longParagraph: true)
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(sample.mark("h1").lowerBound)) else { return }
        // Past the moment in which a scroll is the script's own.
        try await Task.sleep(nanoseconds: 500_000_000)
        host.coordinator.show(place(sample.mark("h1").lowerBound + 8))
        _ = await host.script("window.scrollBy(0, 400)")
        let isHeard = await host.wait(5) { host.coordinator.lastScroll != nil }
        XCTAssertTrue(isHeard, "the page did not report the scroll")
    }

    // MARK: - A Page Replaced While It Loads

    /// WebKit's word that a replaced page finished, or failed, can come
    /// after the next load began and before that load reached WebKit: it is
    /// the old page's word. Taken for the new page's, it set the old page up
    /// with the new page's map, which never fits, and the highlights stopped
    /// in a chapter that has no fault.
    func testALateWordOfAReplacedPageIsNotTakenForTheNewOnes() async throws {
        let sample = Fixtures.sample()
        let next = Chapter(title: "Two", text: "Another chapter. It has two sentences.")
        let host = FormattedTextHost(chapters: [sample.chapter, next])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        let replaced = try XCTUnwrap(host.coordinator.navigation, "the first load has no navigation")

        // The next chapter's load begins, and in the same turn, before it
        // reaches WebKit, the old page's words arrive.
        host.coordinator.show(place(3, chapter: 1))
        host.coordinator.webView(host.coordinator.webView, didFinish: replaced)
        host.coordinator.webView(host.coordinator.webView, didFail: replaced, withError: URLError(.cancelled))
        let settled = await host.wait { host.settled.count >= 2 }
        XCTAssertTrue(settled, "no second page settled")
        // A round trip more, for a wrong set-up's answer to come back.
        _ = await host.coordinator.scriptState()

        XCTAssertEqual(host.settled, [true, true], "the old page was set up with the new page's map")
        XCTAssertNil(host.coordinator.problem)
        XCTAssertTrue(host.coordinator.isReady)
        XCTAssertEqual(host.coordinator.shown?.chapterIndex, 1)
        XCTAssertNotNil(host.coordinator.navigation)
        XCTAssertFalse(host.coordinator.navigation === replaced)
    }

    // MARK: - Focus

    /// Nothing takes focus unasked. Asked, focus goes to the block being
    /// spoken, and the page reports it; asked while a page loads, it waits
    /// for the page.
    func testFocusGoesToTheSpokenBlockOnlyWhenAsked() async throws {
        let sample = Fixtures.sample()
        let next = Chapter(title: "Two", text: "Another chapter. It has two sentences.")
        let host = FormattedTextHost(chapters: [sample.chapter, next])
        defer { host.takeDown() }
        guard await host.load(place(sample.mark("second").lowerBound)) else { return }
        let untouched = await host.coordinator.scriptState()
        XCTAssertEqual(untouched["active"] as? String, "", "the page took focus unasked")
        XCTAssertEqual(host.focusRequests, 0)
        XCTAssertNil(host.coordinator.focusedBlock)

        host.coordinator.focusSpokenBlock()
        let focused = await host.coordinator.scriptState()
        XCTAssertEqual(host.focusRequests, 1)
        XCTAssertEqual(focused["active"] as? String, "b8")
        XCTAssertEqual(host.coordinator.focusedBlock, 8, "the page did not report the focus")

        // Asked while the next chapter's page loads.
        let before = host.settled.count
        host.coordinator.show(place(20, chapter: 1))
        host.coordinator.focusSpokenBlock()
        XCTAssertEqual(host.focusRequests, 1, "focus was taken before the page was ready")
        let settled = await host.wait { host.settled.count > before }
        XCTAssertTrue(settled, "the next chapter's page did not settle")
        let waited = await host.coordinator.scriptState()
        XCTAssertEqual(host.focusRequests, 2)
        XCTAssertEqual(waited["active"] as? String, "b0")
    }

    /// Asks for focus on the spoken block while chapter 1's page loads in
    /// `host`, lets `move` say where the person went meanwhile, and waits
    /// for the page; returns the page's focused element's id, or nil when
    /// the page never settled.
    private func focusAskedDuringALoad(in host: FormattedTextHost, then move: () -> Void) async -> String? {
        let before = host.settled.count
        host.coordinator.show(place(20, chapter: 1))
        host.coordinator.focusSpokenBlock()
        XCTAssertTrue(host.coordinator.owesFocus, "the focus asked for while the page loads does not wait")
        move()
        guard await host.wait(until: { host.settled.count > before }) else {
            XCTFail("the next chapter's page did not settle")
            return nil
        }
        XCTAssertFalse(host.coordinator.owesFocus, "a focus still waits after the page settled")
        return await host.coordinator.scriptState()["active"] as? String
    }

    /// Two chapters, for the tests of a focus that waits for a page.
    private func twoChapters() -> [Chapter] {
        [Fixtures.sample().chapter, Chapter(title: "Two", text: "Another chapter. It has two sentences.")]
    }

    /// A focus asked for while a page loads is dropped, and the page takes
    /// no focus at the load's end, when the person moved elsewhere first:
    /// by a command of the app's or a move of VoiceOver's the app saw, to
    /// another window, or to another control of the same window (B57).
    func testAFocusThatWaitsIsDroppedWhenFocusMovedElsewhere() async throws {
        // Three views that may hold the keyboard, kept alive to the end.
        let slider = NSView(), field = NSView()
        let moves: [(name: String, move: (FormattedTextHost) -> Void)] = [
            ("the app said focus went elsewhere", { $0.coordinator.focusWentElsewhere() }),
            ("the window is no longer the key window", { $0.windowIsActive = false }),
            ("another control took the keyboard", { $0.keyboardHolderElsewhere = ObjectIdentifier(field) }),
        ]
        for (name, move) in moves {
            let host = FormattedTextHost(chapters: twoChapters())
            defer { host.takeDown() }
            guard await host.load(place(0)) else { return }
            // The keyboard is on a control outside the text when focus is asked for.
            host.keyboardHolderElsewhere = ObjectIdentifier(slider)
            guard let active = await focusAskedDuringALoad(in: host, then: { move(host) }) else { return }
            XCTAssertEqual(active, "", "the page took focus at the load's end though \(name)")
            XCTAssertEqual(host.focusRequests, 0, "the view took the keyboard though \(name)")
        }
    }

    /// A focus asked for while a page loads is given at the load's end when
    /// nothing moved: the keyboard stayed where it was, or left a view for
    /// no view, as it does when the text a switch replaced goes (B57).
    func testAFocusThatWaitsIsGivenWhenNothingMoved() async throws {
        let slider = NSView()
        let moves: [(name: String, move: (FormattedTextHost) -> Void)] = [
            ("nothing moved", { _ in }),
            ("the keyboard left its view for none", { $0.keyboardHolderElsewhere = nil }),
        ]
        for (name, move) in moves {
            let host = FormattedTextHost(chapters: twoChapters())
            defer { host.takeDown() }
            guard await host.load(place(0)) else { return }
            host.keyboardHolderElsewhere = ObjectIdentifier(slider)
            guard let active = await focusAskedDuringALoad(in: host, then: { move(host) }) else { return }
            XCTAssertEqual(active, "b0", "the page did not take the focus that waited, though \(name)")
            XCTAssertEqual(host.focusRequests, 1)
        }
    }

    /// A newer focus request replaces an older one that waits: it is given
    /// once, judged by where the keyboard was when the newer was made, and
    /// a request made after one was dropped is given too (B57).
    func testANewerFocusRequestReplacesAnOlderOne() async throws {
        let slider = NSView(), field = NSView()
        let host = FormattedTextHost(chapters: twoChapters())
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        // Asked with the keyboard on one control, then again from another:
        // by the older request's measure the person moved, by the newer's
        // they did not.
        host.keyboardHolderElsewhere = ObjectIdentifier(slider)
        var active = await focusAskedDuringALoad(in: host) {
            host.keyboardHolderElsewhere = ObjectIdentifier(field)
            host.coordinator.focusLastOrSpokenBlock()
        }
        XCTAssertEqual(active, "b0", "the newer request did not replace the older one")
        XCTAssertEqual(host.focusRequests, 1, "the two requests were both given")

        // Dropped, then asked again before the page was ready.
        let before = host.settled.count
        host.coordinator.show(place(0))
        host.coordinator.focusSpokenBlock()
        host.coordinator.focusWentElsewhere()
        XCTAssertFalse(host.coordinator.owesFocus)
        host.coordinator.focusSpokenBlock()
        let settled = await host.wait { host.settled.count > before }
        XCTAssertTrue(settled, "the first chapter's page did not settle")
        active = await host.coordinator.scriptState()["active"] as? String
        XCTAssertEqual(active, "b0", "a request made after a dropped one was not given")
        XCTAssertEqual(host.focusRequests, 2)
    }

    // MARK: - A Page That Has Come In (B357)

    /// A page that comes in while the listener is outside the text is told
    /// of, once, which is how the iPhone's VoiceOver learns that it is there:
    /// the book's first, another chapter's, and one whose waiting focus was
    /// dropped. A page that a focus leads to isn't, nor one that comes in
    /// under VoiceOver, nor one that cannot be shown.
    func testAPageIsToldOfToAListenerOutsideTheText() async throws {
        let host = FormattedTextHost(chapters: twoChapters())
        defer { host.takeDown() }
        var told = 0
        host.coordinator.pageCameIn = { told += 1 }
        guard await host.load(place(0)) else { return }
        XCTAssertEqual(told, 1, "the book's first page")

        guard await focusAskedDuringALoad(in: host, then: {}) != nil else { return }
        XCTAssertEqual(told, 1, "a page that a waiting focus led to")
        guard await host.load(place(0)) else { return }
        XCTAssertEqual(told, 2, "another chapter's page")
        guard await focusAskedDuringALoad(in: host, then: { host.coordinator.focusWentElsewhere() }) != nil else { return }
        XCTAssertEqual(told, 3, "a page whose waiting focus was dropped")

        host.focusIsInView = true
        host.following.movesVoiceOver = true
        guard await host.load(place(0)) else { return }
        XCTAssertEqual(told, 3, "a page under VoiceOver")

        host.focusIsInView = false
        let latest = try XCTUnwrap(host.coordinator.navigation)
        host.coordinator.webView(host.coordinator.webView, didFail: latest, withError: URLError(.cannotDecodeContentData))
        XCTAssertEqual(host.coordinator.problem, .cannotShow)
        XCTAssertEqual(told, 3, "a page that cannot be shown")
    }

    // MARK: - Activation

    /// A click with `detail` 0, which is what VoiceOver's press sends, and a
    /// double click (`detail` 2) on a block play from the block's start
    /// while the book is paused; a single click plays nothing, and nothing
    /// plays over a book that is playing.
    func testAPressOrADoubleClickPlaysFromTheBlockWhilePaused() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        /// Sends block `id` a click of `detail` from TextMouth's world.
        func click(_ id: String, detail: Int) async {
            _ = try? await host.coordinator.webView.callAsyncJavaScript(
                "document.getElementById(id).dispatchEvent(new MouseEvent('click', {bubbles: true, detail: detail}))",
                arguments: ["id": id, "detail": detail], in: nil, contentWorld: FormattedTextLockdown.world
            )
            // The message crosses from the page's process.
            _ = await host.coordinator.scriptState()
        }

        await click("b2", detail: 1)
        XCTAssertEqual(host.played, [], "a single click played")
        await click("b2", detail: 0)
        await click("b6", detail: 2)
        XCTAssertEqual(host.played, [place(sample.mark("rtl").lowerBound), place(sample.mark("h2").lowerBound)])

        host.isPaused = false
        await click("b2", detail: 0)
        XCTAssertEqual(host.played.count, 2, "a press played over a playing book")
    }

    /// An accessibility press on a paragraph, made as VoiceOver makes it,
    /// reaches the script as an activation and plays from the paragraph.
    /// A host WebKit does not answer, one without the Accessibility
    /// permission, skips (`skipUnlessTrustedAccessibilityClient`); in one it
    /// answers, a tree that never appears fails, so a run of this class
    /// alone cannot pass over it. GitHub's runner leaves this test out
    /// (`Scripts/agents/runner-skips.conf`).
    func testAnAccessibilityPressOnAParagraphPlaysFromIt() async throws {
        try skipUnlessTrustedAccessibilityClient()
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }

        var elements: [ClientControl] = []
        let appeared = await host.wait(20) {
            elements = self.clientElements(in: host.coordinator.webView)
            return elements.contains { $0.role == "AXWebArea" }
        }
        XCTAssertTrue(appeared, "No web area among \(elements.count) elements, though this test host holds the Accessibility permission")
        guard appeared else { return }
        // A paragraph is a group holding its text; the group comes just before the text.
        let textIndex = try XCTUnwrap(
            elements.firstIndex { $0.role == "AXStaticText" && $0.value.hasPrefix("Last paragraph") },
            "the last paragraph's text is not in the tree"
        )
        let paragraph = try XCTUnwrap(textIndex > 0 ? elements[textIndex - 1] : nil)
        XCTAssertEqual(paragraph.role, "AXGroup")
        XCTAssertTrue(paragraph.perform(kAXPressAction as String), "the paragraph offers no press")
        let played = await host.wait(5) { !host.played.isEmpty }
        XCTAssertTrue(played, "the press did not reach the script")
        XCTAssertEqual(host.played, [place(sample.mark("last").lowerBound)])
    }

    // MARK: - A Map That Does Not Fit

    /// A document whose text is not the length its map says is a bug: the
    /// page refuses the map, the coordinator says it cannot follow, and
    /// nothing is painted rather than the wrong words.
    func testAMapThatDoesNotFitStopsTheHighlights() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        var told = 0
        host.coordinator.pageCameIn = { told += 1 }
        host.coordinator.write = { chapter, window, _ in
            var written = FormattedChapterWriter.write(chapter, range: window)
            // The first block's map made one unit longer than its text.
            if let first = written.blocks.first {
                written.blocks = [FormattedBlock(kind: first.kind, range: first.range.lowerBound..<(first.range.upperBound + 1))]
                    + written.blocks.dropFirst()
            }
            return written
        }
        guard await host.load(place(0)) else { return }

        XCTAssertEqual(host.settled, [false])
        XCTAssertEqual(host.coordinator.problem, .cannotFollow)
        XCTAssertEqual(told, 1, "VoiceOver can read the page all the same")
        XCTAssertFalse(host.coordinator.isReady)
        host.coordinator.show(place(sample.mark("second").lowerBound))
        let state = await host.coordinator.scriptState()
        XCTAssertEqual(state["blocks"] as? Int, 0)
        XCTAssertEqual(state["sentence"] as? [String], [])
        XCTAssertEqual(state["currentBlocks"] as? [String], [])
        XCTAssertEqual(BookContentWording.cannotFollow, "Formatted text can't follow the speech in this chapter.")

        // A switch made with focus on the plain text still brings focus to
        // the view, though to no block of a page it cannot follow.
        host.coordinator.focusSpokenBlock()
        XCTAssertEqual(host.focusRequests, 1)
        let unfocused = await host.coordinator.scriptState()
        XCTAssertEqual(unfocused["active"] as? String, "")
    }

    /// WebKit's word that the latest load failed, a bug since the page is
    /// served from memory, makes the view say the text cannot be shown, where
    /// it used to be logged alone under a blank view.
    func testAFailedLoadSaysTheTextCannotBeShown() async throws {
        let host = FormattedTextHost(chapters: [Fixtures.sample().chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        let latest = try XCTUnwrap(host.coordinator.navigation)

        host.coordinator.webView(host.coordinator.webView, didFail: latest, withError: URLError(.cannotDecodeContentData))
        XCTAssertEqual(host.coordinator.problem, .cannotShow)
        XCTAssertFalse(host.coordinator.isReady, "a failed page still takes the highlights")
        XCTAssertEqual(host.settled, [true, false])
        XCTAssertEqual(BookContentWording.cannotShow, "Formatted text can't be shown.")
    }

    /// A page whose web content process ended (WebKit ends one that takes
    /// too much memory, and the iPhone's system ends one in the background)
    /// is loaded again; once the reloaded page is ready, a later end loads it
    /// again. (Phase 0 loaded a page again once, so its second end in a long
    /// chapter, on the iPhone, left "can't be shown" until the chapter
    /// changed.) When its process ends again before the reload is ready, the
    /// view says the text cannot be shown. WebKit's word is sent here by
    /// hand: no process is ended.
    func testAPageWhoseProcessEndsIsLoadedAgainUntilAReloadFails() async throws {
        let host = FormattedTextHost(chapters: [Fixtures.sample().chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        let delegate: WKNavigationDelegate = host.coordinator

        for loads in 2...3 {
            delegate.webViewWebContentProcessDidTerminate?(host.coordinator.webView)
            XCTAssertFalse(host.coordinator.isReady, "a page whose process ended still takes the highlights")
            let reloaded = await host.wait { host.settled.count == loads }
            XCTAssertTrue(reloaded, "the page was not loaded again after end \(loads - 1)")
            XCTAssertEqual(host.settled, Array(repeating: true, count: loads))
            XCTAssertNil(host.coordinator.problem)
            let state = await host.coordinator.scriptState()
            XCTAssertEqual(state["blocks"] as? Int, host.coordinator.chapter?.blocks.count)
        }

        // The process ends, and ends again while the reload is on its way.
        delegate.webViewWebContentProcessDidTerminate?(host.coordinator.webView)
        delegate.webViewWebContentProcessDidTerminate?(host.coordinator.webView)
        XCTAssertEqual(host.coordinator.problem, .cannotShow)
        XCTAssertFalse(host.coordinator.isReady)
        XCTAssertNil(host.coordinator.navigation, "a load still on its way would be taken for the page")
        XCTAssertEqual(host.settled, [true, true, true, false])
        _ = await host.wait(1) { host.settled.count > 4 }
        XCTAssertEqual(host.settled, [true, true, true, false], "the abandoned reload settled after all")
    }

    /// While the app may not load (the iPhone in the background), a page
    /// whose process ended takes no paints and loads nothing; it loads once
    /// the app is active again, and only then. An app that becomes active
    /// with no page owed loads nothing, and a reload under way whose process
    /// ends in the background is put off, not given up.
    func testAPageWhoseProcessEndsInTheBackgroundLoadsOnceTheAppIsActive() async throws {
        let sample = Fixtures.sample()
        let host = FormattedTextHost(chapters: [sample.chapter])
        defer { host.takeDown() }
        guard await host.load(place(0)) else { return }
        let delegate: WKNavigationDelegate = host.coordinator
        var mayLoad = false
        host.coordinator.mayLoad = { mayLoad }

        host.coordinator.appBecameActive()
        delegate.webViewWebContentProcessDidTerminate?(host.coordinator.webView)
        XCTAssertFalse(host.coordinator.isReady, "a page whose process ended still takes the highlights")
        XCTAssertNil(host.coordinator.problem, "a page waiting to load again said it cannot be shown")
        XCTAssertNil(host.coordinator.navigation, "the page loaded in the background")
        host.coordinator.show(place(sample.mark("second").lowerBound))
        _ = await host.wait(1) { host.settled.count > 1 }
        XCTAssertEqual(host.settled, [true], "the page loaded in the background")

        mayLoad = true
        host.coordinator.appBecameActive()
        let reloaded = await host.wait { host.settled.count == 2 }
        XCTAssertTrue(reloaded, "the page did not load once the app was active")
        XCTAssertEqual(host.settled, [true, true])
        XCTAssertNil(host.coordinator.problem)
        let state = await host.coordinator.scriptState()
        XCTAssertEqual(state["currentBlocks"] as? [String], ["b8"], "the reloaded page does not show the place")

        host.coordinator.appBecameActive()
        _ = await host.wait(1) { host.settled.count > 2 }
        XCTAssertEqual(host.settled, [true, true], "an app become active with no page owed loaded one")

        // A reload under way, its process ended in the background before it
        // was ready: the system's doing, so the reload is put off, never
        // given up for a page whose process ends at every load.
        delegate.webViewWebContentProcessDidTerminate?(host.coordinator.webView)
        mayLoad = false
        delegate.webViewWebContentProcessDidTerminate?(host.coordinator.webView)
        XCTAssertNil(host.coordinator.problem, "an end in the background gave the page up")
        mayLoad = true
        host.coordinator.appBecameActive()
        let reloadedAgain = await host.wait { host.settled.count == 3 }
        XCTAssertTrue(reloadedAgain, "the page put off in the background did not load once the app was active")
        XCTAssertEqual(host.settled, [true, true, true])
        XCTAssertNil(host.coordinator.problem)
    }

    /// The page the coordinator loads declares the language its reader
    /// names, as WebKit parsed it: on a paragraph, and not on a picture's
    /// words or the document element.
    func testTheCoordinatorsPageDeclaresItsReadersLanguage() async throws {
        let host = FormattedTextHost(chapters: [Fixtures.sample().chapter])
        defer { host.takeDown() }
        host.coordinator.reader?.language = "he"
        var written: [String?] = []
        host.coordinator.write = { chapter, window, language in
            written.append(language)
            return FormattedChapterWriter.write(chapter, range: window, language: language)
        }
        guard await host.load(place(0)) else { return }

        XCTAssertEqual(written, ["he"])
        let languages = try await host.coordinator.webView.callAsyncJavaScript(
            "return [document.getElementById('b1').lang, document.getElementById('b3').lang, document.documentElement.lang]",
            arguments: [:], in: nil, contentWorld: FormattedTextLockdown.world
        ) as? [String]
        XCTAssertEqual(languages, ["he", "", ""])
    }
}
