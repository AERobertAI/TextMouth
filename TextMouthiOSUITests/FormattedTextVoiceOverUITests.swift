import XCTest

/// VoiceOver in the iPhone's formatted text (FR78's phase 2), driven through Xcode 27's `XCUIDevice.shared.voiceOverService`
/// as TL50's probe is: what VoiceOver says for the text's paragraphs, that it stays on its paragraph while the book plays
/// (nothing moves VoiceOver unasked), and that with Move VoiceOver to the spoken paragraph on it goes with the speech while
/// it is in the text and is left alone once it is on a control.
///
/// While the book plays, VoiceOver says "Current location" each time the page moves `aria-current="location"` to the
/// paragraph speech has come to, wherever VoiceOver is (`currentLocationWords`). Those words name no element, so where
/// they hide VoiceOver's place, the tests read it by moving VoiceOver back and forward again (`wordsWhereVoiceOverIs`).
///
/// **They turn VoiceOver on**, so they follow the probe's rule to the letter (`VoiceOverProbeUITests`): each skips unless
/// the probe's variable is 1, which only a run sent by hand with the probe's request key sets, on a GitHub runner; each
/// leaves VoiceOver alone when it is on already; and each turns it off in a teardown added before it is turned on. They
/// press Play, which sounds, so they also need the runner's leave to sound (`requireSound`). No train, suite, or command on
/// the development Mac runs them.
///
/// Every call is written as it returns, on a line that begins `VOPROBE formatted-hold` or `VOPROBE formatted-follow`
/// (`VoiceOverProbeRecord`), so the job's log keeps what VoiceOver said even where a test fails or never ends. What no test
/// here can do is press with VoiceOver: the service moves VoiceOver and reads its words, and has no call for a double tap
/// or the two-finger double tap, so Play from VoiceOver's place and a paragraph's activation stay hand checks.
final class FormattedTextVoiceOverUITests: TextMouthUITestCase {
    /// The first word of each paragraph of the book, which no other paragraph holds: how a test tells which paragraph
    /// VoiceOver is on from its words.
    static let marks = [
        "Anchor", "Bellows", "Compass", "Dory", "Eddy", "Fathom", "Gaff", "Halyard", "Inlet", "Jetty",
        "Keel", "Lantern", "Mooring", "Narrows", "Oarlock", "Painter", "Quay", "Rudder", "Skiff", "Thwart",
    ]

    /// The book's title, its file's name.
    static let title = "VoiceOver Follow Sample"

    /// The book: one chapter of twenty short paragraphs, each begun by its mark. At the default speed a paragraph takes
    /// a few seconds to speak, so speech crosses several while a test watches, and the book outlasts the test.
    static let text = marks.enumerated()
        .map { "\($1) is the first word of paragraph \($0 + 1), which goes on for about a dozen plain words more." }
        .joined(separator: "\n\n") + "\n"

    /// How long VoiceOver is left on its paragraph while the book plays, in the first test: long enough for speech to
    /// reach another paragraph.
    static let holdSeconds: TimeInterval = 10

    /// How long the second test watches VoiceOver for a move with the speech, and how often it asks for its words.
    static let followSeconds: TimeInterval = 24
    static let followInterval: TimeInterval = 2

    /// The mark of the paragraph the first test puts VoiceOver on: far enough on that speech does not reach it while the
    /// test watches.
    static let heldMark = "Keel"

    /// What VoiceOver says by itself, wherever it is, each time the page moves `aria-current="location"` to the paragraph
    /// speech has come to: about once a paragraph, in the run sent by hand on Dec 8. They are no element's words, so they
    /// never tell where VoiceOver is.
    static let currentLocationWords = "Current location"

    /// Why a test stops when VoiceOver cannot be turned on: thrown, so the test fails with the record's lines.
    struct VoiceOverDidNotStart: Error, CustomStringConvertible {
        /// The record's lines so far.
        let lines: [String]

        var description: String {
            "VoiceOver did not start:\n" + lines.joined(separator: "\n")
        }
    }

    /// The index in `marks` of the paragraph whose mark `words` hold, or nil when they hold none: VoiceOver is on no
    /// paragraph of the text.
    static func paragraph(in words: String?) -> Int? {
        guard let words else { return nil }
        return marks.firstIndex { words.contains($0) }
    }

    /// Opens the book in the reader with its text shown as formatted text, presses Play, and turns VoiceOver on; returns
    /// the app and VoiceOver's service. Play is pressed first, since with VoiceOver on a tap moves VoiceOver's focus.
    /// Skips unless the probe's variable and the runner's leave to sound are both there, and when VoiceOver is on already.
    @available(iOS 27.0, *)
    private func playTheFormattedBookUnderVoiceOver(
        arguments: [String] = [],
        record: VoiceOverProbeRecord
    ) throws -> (app: XCUIApplication, service: XCUIVoiceOverService) {
        let service = XCUIDevice.shared.voiceOverService
        try XCTSkipIf(service.isEnabled, VoiceOverProbeUITests.alreadyOnReason)
        let book = try writeFileToSend(named: "\(Self.title).txt", data: Data(Self.text.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book, arguments: arguments)
        let button = try showTextAsButton(in: app)
        try press(button, expecting: "Formatted text", in: app)
        XCTAssertTrue(
            app.webViews.firstMatch.staticTexts.firstMatch.waitForExistence(timeout: Self.patience),
            "The formatted text holds no words:\n\(app.debugDescription)"
        )
        try pressPlay(in: app)
        turnVoiceOverOffAtTheEnd(service, record: record)
        guard record.action("enable", { try service.enable() }) else {
            throw VoiceOverDidNotStart(lines: record.lines)
        }
        return (app, service)
    }

    /// Moves VoiceOver forward, at most `limit` times, until `wanted` holds for its words where it is; returns those words,
    /// or nil when it never got there. A move answered by "Current location" alone is read again by moving
    /// (`wordsWhereVoiceOverIs`), since those words hide where the move went.
    @available(iOS 27.0, *)
    private func moveForward(
        _ service: XCUIVoiceOverService,
        record: VoiceOverProbeRecord,
        limit: Int,
        until wanted: (String) -> Bool
    ) -> String? {
        for move in 1...max(1, limit) {
            var words = record.speech("moveForward \(move)") { try service.moveForward() }
            if words == Self.currentLocationWords {
                words = wordsWhereVoiceOverIs(service, record: record)
            }
            if let words, wanted(words) {
                return words
            }
        }
        return nil
    }

    /// VoiceOver's words for the element it is on now, read by a move back and a move forward again: `currentSpeech`
    /// gives only the last thing VoiceOver said, which while the book plays may be "Current location"
    /// (`currentLocationWords`). Read twice at most, since VoiceOver says that about once a paragraph and the two moves
    /// take about a second. Nil when no other words came back.
    @available(iOS 27.0, *)
    private func wordsWhereVoiceOverIs(_ service: XCUIVoiceOverService, record: VoiceOverProbeRecord) -> String? {
        for attempt in 1...2 {
            record.speech("moveBackward to read VoiceOver's place \(attempt)") { try service.moveBackward() }
            let words = record.speech("moveForward to read VoiceOver's place \(attempt)") { try service.moveForward() }
            if let words, words != Self.currentLocationWords {
                return words
            }
        }
        return nil
    }

    /// Nothing moves VoiceOver unasked (the user's rule, Q19): put on a paragraph of the formatted text while the book
    /// plays, with the settings as they start (Move VoiceOver to the spoken paragraph off), VoiceOver is still on it ten
    /// seconds later, as speech and its highlight have moved through other paragraphs: a move back and forward again lands
    /// on it. Each paragraph's words are its text. Last, VoiceOver said nothing meanwhile, which fails by name while the
    /// page's moves of `aria-current` make it say "Current location" (`currentLocationWords`).
    func testVoiceOverStaysOnItsParagraphWhileTheBookPlays() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment[VoiceOverProbeUITests.probeVariable] == "1", VoiceOverProbeUITests.skipReason
        )
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let record = VoiceOverProbeRecord(place: "formatted-hold", budget: VoiceOverProbeUITests.budget)
        let (app, service) = try playTheFormattedBookUnderVoiceOver(record: record)
        let held = try XCTUnwrap(Self.marks.firstIndex(of: Self.heldMark))

        // Back, the title, then the text's paragraphs in order, up to the one to hold.
        let reached = try XCTUnwrap(
            moveForward(service, record: record, limit: held + 8) { Self.paragraph(in: $0) == held },
            "VoiceOver never reached the paragraph that begins \(Self.heldMark):\n" + record.lines.joined(separator: "\n")
        )
        XCTAssertTrue(
            reached.contains("is the first word of paragraph \(held + 1)"),
            "VoiceOver's words for a paragraph are not its text: \(reached)"
        )

        RunLoop.current.run(until: Date().addingTimeInterval(Self.holdSeconds))
        XCTAssertTrue(app.buttons["Pause"].exists, "The book stopped playing under VoiceOver, so nothing was tested:\n\(app.debugDescription)")
        // What VoiceOver said last, asked before the test moves it again.
        let heard = record.speech("currentSpeech after \(Int(Self.holdSeconds)) s of playing") { try service.currentSpeech() }
        let here = wordsWhereVoiceOverIs(service, record: record)
        XCTAssertEqual(
            Self.paragraph(in: here), held,
            "VoiceOver is not on its paragraph after the book played, so its focus moved: \(here ?? "nothing")"
        )
        // Checked last, so a run shows first that VoiceOver's place held.
        XCTAssertEqual(
            heard, reached,
            heard == Self.currentLocationWords
                ? "VoiceOver, still on its paragraph, said \"Current location\" unasked as the page moved aria-current"
                : "VoiceOver said something new while the book played"
        )
    }

    /// With Move VoiceOver to the spoken paragraph on, VoiceOver, once it is in the text, goes with the speech to a later
    /// paragraph without being moved; put on a control outside the text, it stays there while the book plays on (question
    /// 46's answer as built: nothing brings it back).
    ///
    /// The setting is turned on as an iPhone that had Follow in Braille on has it: the launch hands the app that old
    /// preference, which the setting starts from, so the carried value is under test too.
    func testMoveVoiceOverFollowsTheSpeechInTheTextAndNotOutsideIt() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment[VoiceOverProbeUITests.probeVariable] == "1", VoiceOverProbeUITests.skipReason
        )
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let record = VoiceOverProbeRecord(place: "formatted-follow", budget: VoiceOverProbeUITests.budget)
        let (app, service) = try playTheFormattedBookUnderVoiceOver(arguments: ["-phoneFollowInBraille", "YES"], record: record)

        // Into the text: its first paragraph, behind the speech by now.
        let enteredWords = try XCTUnwrap(
            moveForward(service, record: record, limit: 8) { Self.paragraph(in: $0) != nil },
            "VoiceOver never reached a paragraph of the text:\n" + record.lines.joined(separator: "\n")
        )
        let entered = try XCTUnwrap(Self.paragraph(in: enteredWords))
        record.note("VoiceOver entered the text on paragraph \(entered + 1)")

        // Watched, never moved: the paragraphs VoiceOver is on as the book plays. "Current location" names none, so it
        // is passed over.
        var seen = [entered]
        let watchEnd = Date().addingTimeInterval(Self.followSeconds)
        while Date() < watchEnd {
            RunLoop.current.run(until: Date().addingTimeInterval(Self.followInterval))
            let words = record.speech("currentSpeech while following") { try service.currentSpeech() }
            if let paragraph = Self.paragraph(in: words), paragraph != seen.last {
                seen.append(paragraph)
            }
        }
        record.note("VoiceOver was on paragraphs \(seen.map { String($0 + 1) }.joined(separator: ", ")) while the book played")
        XCTAssertTrue(app.buttons["Pause"].exists, "The book stopped playing under VoiceOver, so nothing was tested:\n\(app.debugDescription)")
        XCTAssertGreaterThan(seen.count, 1, "VoiceOver never moved with the speech: it stayed on paragraph \(entered + 1)")
        XCTAssertEqual(seen, seen.sorted(), "VoiceOver went back to an earlier paragraph as the book played on")

        // Out of the text: a tap under VoiceOver moves its focus to the control, whose words VoiceOver says, unless
        // "Current location" came after them. If the tap left VoiceOver where it was, it walks to the control.
        let control = VoiceOverProbeUITests.focusControl
        app.buttons[control].tap()
        var words = record.speech("currentSpeech after the tap on \(control)") { try service.currentSpeech() }
        if words == Self.currentLocationWords {
            words = wordsWhereVoiceOverIs(service, record: record)
        }
        if words?.hasPrefix(control) != true {
            words = moveForward(service, record: record, limit: Self.marks.count + 6) { $0.hasPrefix(control) }
        }
        _ = try XCTUnwrap(words, "VoiceOver never reached \(control):\n" + record.lines.joined(separator: "\n"))

        RunLoop.current.run(until: Date().addingTimeInterval(Self.holdSeconds))
        XCTAssertTrue(app.buttons["Pause"].exists, "The book stopped playing, so leaving the text tested nothing:\n\(app.debugDescription)")
        let after = wordsWhereVoiceOverIs(service, record: record)
        XCTAssertTrue(
            after?.hasPrefix(control) == true,
            "VoiceOver was brought back into the text after it had left: it is on \(after ?? "nothing"), not \(control)"
        )
    }
}
