import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// FR78's phase 2 in a hosted `WKWebView`, driven through the coordinator
/// with made-up places and choices: Highlight each word, Move VoiceOver to
/// the spoken paragraph, Play from VoiceOver's place, and Previous part and
/// Next part in a chapter longer than the view shows at once.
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

    /// Runs `body`, a function body, in the script's world of `host`'s
    /// page, as the coordinator calls the script; nil when the call fails.
    @discardableResult
    private func script(_ body: String, _ arguments: [String: Any] = [:], in host: FormattedTextHost) async -> Any? {
        try? await host.coordinator.webView.callAsyncJavaScript(
            body, arguments: arguments, in: nil, contentWorld: FormattedTextLockdown.world
        )
    }

    /// The id of the page's focused element in `host`, "" when none has
    /// focus: where VoiceOver's cursor would be.
    private func focused(in host: FormattedTextHost) async -> String {
        await host.coordinator.scriptState()["active"] as? String ?? "?"
    }

    /// Puts the page's focus on block `index`, as VoiceOver's own move
    /// does, and waits for the page's report of it to cross.
    private func moveVoiceOver(toBlock index: Int, in host: FormattedTextHost) async {
        await script("return textmouth.focusBlock(index)", ["index": index], in: host)
        _ = await host.coordinator.scriptState()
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
        let found = await script(
            "return [previous, next].map((id) => document.getElementById(id) !== null)",
            ["previous": FormattedTextScript.previousPartID, "next": FormattedTextScript.nextPartID],
            in: host
        )
        return found as? [Bool] ?? []
    }

    /// Presses the page's button `id`, as VoiceOver's press does, and waits
    /// for the page the press loads; false when none settled.
    private func press(_ id: String, in host: FormattedTextHost) async -> Bool {
        let before = host.settled.count
        await script("document.getElementById(id).click()", ["id": id], in: host)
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

        await script("document.getElementById(id).focus()", ["id": FormattedTextScript.nextPartID], in: host)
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
        await script("document.getElementById(id).click()", ["id": FormattedTextScript.nextPartID], in: host)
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
