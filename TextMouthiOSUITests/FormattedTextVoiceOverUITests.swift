import XCTest

/// VoiceOver in the iPhone's formatted text (FR78's phase 2), driven through Xcode 27's `XCUIDevice.shared.voiceOverService`
/// as TL50's probe is: what VoiceOver says for the text's paragraphs, that it stays on its paragraph while the book plays
/// (nothing moves VoiceOver unasked), and that with Move VoiceOver to the spoken paragraph on it goes with the speech while
/// it is in the text and is left alone once it is on a control.
///
/// The page marks the paragraph the book rests in with `aria-current="location"` only while the book is paused (B58,
/// question 83's answer a). It once moved the mark with the speech, and VoiceOver said "Current location" at each move,
/// wherever it was (`currentLocationWords`): the tests that play fail by name on those words, and the pause test writes
/// what VoiceOver says as the book pauses and for the paragraph it rests in. The words name no element, so where they
/// hide VoiceOver's place, the tests read it by moving VoiceOver back and forward again (`wordsWhereVoiceOverIs`).
///
/// **They turn VoiceOver on**, so they follow the probe's rule to the letter (`VoiceOverProbeUITests`): each skips unless
/// the probe's variable is 1, which only a run sent by hand with the probe's request key sets, on a GitHub runner; each
/// leaves VoiceOver alone when it is on already; and each turns it off in a teardown added before it is turned on. They
/// press Play, which sounds, so they also need the runner's leave to sound (`requireSound`). No train, suite, or command on
/// the development Mac runs them.
///
/// Every call is written as it returns, on a line that begins `VOPROBE` and the test's place (`formatted-hold`,
/// `formatted-follow`, `formatted-pause`, `formatted-way`, `formatted-breaks`, `formatted-structure`, `formatted-size`;
/// `VoiceOverProbeRecord`), so the job's log keeps what VoiceOver said even where a test fails or never ends. The service
/// moves VoiceOver and reads its words, and has no call for a double tap or the two-finger double tap, so Play from
/// VoiceOver's place and a paragraph's activation stay hand checks; the pause test tries the element's own `doubleTap()`
/// instead.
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

    /// What VoiceOver says by itself, wherever it is, when the page moves `aria-current="location"`: once a paragraph
    /// while the book played, in the run sent by hand on Dec 8, when the page moved it with the speech (B58). It marks a
    /// paragraph only while the book rests now, so a book that plays must never make VoiceOver say them. They are no
    /// element's words, so they never tell where VoiceOver is.
    static let currentLocationWords = "Current location"

    /// The lines of `record`, from line `start` on, in which VoiceOver said "Current location" (`currentLocationWords`),
    /// alone or among other words.
    @available(iOS 27.0, *)
    private func currentLocationLines(in record: VoiceOverProbeRecord, from start: Int = 0) -> [String] {
        record.lines.dropFirst(start).filter { line in
            line.contains(" spoke \"") && line.localizedCaseInsensitiveContains(Self.currentLocationWords)
        }
    }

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

    /// Opens the book `title`, a plain text file of `text`, in the reader with its text shown as formatted text, presses
    /// Play, and turns VoiceOver on; returns the app and VoiceOver's service. Play is pressed first, since with VoiceOver
    /// on a tap moves VoiceOver's focus. Skips unless the probe's variable and the runner's leave to sound are both there,
    /// and when VoiceOver is on already.
    @available(iOS 27.0, *)
    private func playTheFormattedBookUnderVoiceOver(
        title: String = FormattedTextVoiceOverUITests.title,
        text: String = FormattedTextVoiceOverUITests.text,
        arguments: [String] = [],
        record: VoiceOverProbeRecord
    ) throws -> (app: XCUIApplication, service: XCUIVoiceOverService) {
        let service = XCUIDevice.shared.voiceOverService
        try XCTSkipIf(service.isEnabled, VoiceOverProbeUITests.alreadyOnReason)
        let book = try writeFileToSend(named: "\(title).txt", data: Data(text.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book, arguments: arguments)
        try showFormattedText(in: app)
        try pressPlay(in: app)
        turnVoiceOverOffAtTheEnd(service, record: record)
        guard record.action("enable", { try service.enable() }) else {
            throw VoiceOverDidNotStart(lines: record.lines)
        }
        return (app, service)
    }

    /// Moves VoiceOver forward, or back with `backward`, at most `limit` times, until `wanted` holds for its words where it
    /// is; returns those words, or nil when it never got there. A move answered by "Current location" alone is read again
    /// by moving (`wordsWhereVoiceOverIs`), since those words hide where the move went.
    @available(iOS 27.0, *)
    private func move(
        _ service: XCUIVoiceOverService,
        record: VoiceOverProbeRecord,
        limit: Int,
        backward: Bool = false,
        until wanted: (String) -> Bool
    ) -> String? {
        for step in 1...max(1, limit) {
            var words = backward
                ? record.speech("moveBackward \(step)", { try service.moveBackward() })
                : record.speech("moveForward \(step)", { try service.moveForward() })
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
    /// gives only the last thing VoiceOver said, which may be "Current location" (`currentLocationWords`) as the page
    /// marks a paragraph. Read twice at most, since VoiceOver said that once a paragraph at most, while the page moved the
    /// mark with the speech, and the two moves take about a second. Nil when no other words came back.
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
    /// on it. Each paragraph's words are its text. Last, VoiceOver said nothing meanwhile, and never "Current location"
    /// (`currentLocationWords`), which it said at each paragraph while the page moved `aria-current` with the speech (B58).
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
            move(service, record: record, limit: held + 8) { Self.paragraph(in: $0) == held },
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
        XCTAssertEqual(currentLocationLines(in: record), [], "VoiceOver said \"Current location\" while the book played")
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
            move(service, record: record, limit: 8) { Self.paragraph(in: $0) != nil },
            "VoiceOver never reached a paragraph of the text:\n" + record.lines.joined(separator: "\n")
        )
        let entered = try XCTUnwrap(Self.paragraph(in: enteredWords))
        record.note("VoiceOver entered the text on paragraph \(entered + 1)")

        // Watched, never moved: the paragraphs VoiceOver is on as the book plays. "Current location", which the book
        // playing must not make VoiceOver say (checked last), names none, so it is passed over here.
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
            words = move(service, record: record, limit: Self.marks.count + 6) { $0.hasPrefix(control) }
        }
        _ = try XCTUnwrap(words, "VoiceOver never reached \(control):\n" + record.lines.joined(separator: "\n"))

        RunLoop.current.run(until: Date().addingTimeInterval(Self.holdSeconds))
        XCTAssertTrue(app.buttons["Pause"].exists, "The book stopped playing, so leaving the text tested nothing:\n\(app.debugDescription)")
        let after = wordsWhereVoiceOverIs(service, record: record)
        XCTAssertTrue(
            after?.hasPrefix(control) == true,
            "VoiceOver was brought back into the text after it had left: it is on \(after ?? "nothing"), not \(control)"
        )
        XCTAssertEqual(currentLocationLines(in: record), [], "VoiceOver said \"Current location\" while the book played")
    }

    // MARK: - Long Pages (FR95)

    /// What begins every paragraph of a long page's book, with its number after it.
    static let stretchWord = "Stretch"

    /// How many of VoiceOver's moves from paragraph to paragraph are timed in each long page.
    static let timedMoves = 20

    /// The time VoiceOver takes in one page of `characters` characters, which the app is asked to show whole: a listener's
    /// app shows 200,000 at most (`FormattedTextFollowPolicy.maximumWindowLength`). Writes the seconds from the press of
    /// Show text as until the test finds the page's words, XCTest's own reading of the page among them, and those of
    /// `timedMoves` moves from paragraph to paragraph, as one `VOPROBE formatted-size` line. The book stays paused. It
    /// asserts only that VoiceOver got through the moves: the numbers are for reading, each size beside the shortest.
    private func timeVoiceOver(inAPageOf characters: Int) throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "formatted-size")
        let tail = " of the shore is walked again, and every boat drawn up on the shingle is counted and written down in the book.\n\n"
        var text = "", number = 0
        while text.utf8.count < characters {
            number += 1
            text += "\(Self.stretchWord) \(number)\(tail)"
        }
        let book = try writeFileToSend(named: "VoiceOver Long Page Sample.txt", data: Data(text.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book, environment: ["TEXTMOUTH_UI_FORMATTED_WINDOW": "20000000"])
        let pressed = Date()
        try showFormattedText(in: app)
        let shown = Date().timeIntervalSince(pressed)
        try turnOn(service, record: record)

        let reached = move(service, record: record, limit: 8) { $0.contains(Self.stretchWord) }
        XCTAssertNotNil(reached, "VoiceOver never reached the text:\n" + record.lines.joined(separator: "\n"))
        var times: [TimeInterval] = []
        for step in 1...Self.timedMoves {
            let began = Date()
            guard let words = record.speech("moveForward in the page \(step)", { try service.moveForward() }),
                  words.contains(Self.stretchWord) else { break }
            times.append(Date().timeIntervalSince(began))
        }
        times.sort()
        let median = times.isEmpty ? "none" : VoiceOverProbeRecord.seconds(times[times.count / 2])
        record.note(
            "characters \(text.utf8.count), paragraphs \(number), shown after \(VoiceOverProbeRecord.seconds(shown)) s, "
                + "\(times.count) moves, median \(median) s, longest \(VoiceOverProbeRecord.seconds(times.last ?? 0)) s"
        )
        XCTAssertEqual(times.count, Self.timedMoves, "VoiceOver stopped on its way through the page")
    }

    /// VoiceOver's time in a page of 20,000 characters, a usual chapter: what the longer ones are read beside.
    func testVoiceOversTimeInAUsualChapter() throws {
        try timeVoiceOver(inAPageOf: 20_000)
    }

    /// VoiceOver's time in the longest page the app shows today.
    func testVoiceOversTimeInTheLongestPageShownToday() throws {
        try timeVoiceOver(inAPageOf: 200_000)
    }

    /// VoiceOver's time in a page of about 1 MB, a long book whole. A longer one would time XCTest and not VoiceOver: to
    /// find an element it reads every paragraph of the page, 9,000 of them here.
    func testVoiceOversTimeInALongBooksPage() throws {
        try timeVoiceOver(inAPageOf: 1_000_000)
    }

    // MARK: - The Paragraph Marked at a Pause (B58)

    /// The pause test's book, its file's name without the extension.
    static let pauseTitle = "VoiceOver Pause Sample"

    /// The pause test's book: a short paragraph for each mark, so that VoiceOver's words for a paragraph, which the
    /// service cuts at 64 characters, keep room for what VoiceOver says after its text, such as that it is the current
    /// location.
    static let pauseText = marks.enumerated()
        .map { "\($1) is paragraph \($0 + 1)." }
        .joined(separator: "\n\n") + "\n"

    /// How long the pause test lets the book play on after VoiceOver is on, before it pauses it. Turning VoiceOver on
    /// takes seconds of its own, so speech is past the first paragraphs by then.
    static let playBeforePauseSeconds: TimeInterval = 1

    /// How long the pause test listens, after each press, for what VoiceOver says by itself, and how often it asks.
    static let listenSeconds: TimeInterval = 3
    static let listenInterval: TimeInterval = 0.5

    /// Why the pause test stops when a press under VoiceOver changed nothing: thrown, so the test fails with the record's
    /// lines.
    struct PressDidNotTake: Error, CustomStringConvertible {
        /// The label of the control pressed.
        let label: String
        /// The record's lines so far.
        let lines: [String]

        var description: String {
            "\(label) was pressed under VoiceOver and nothing changed:\n" + lines.joined(separator: "\n")
        }
    }

    /// Presses the reader's Play / Pause control, labelled `label`, as a VoiceOver user does: a tap, which with VoiceOver
    /// on moves VoiceOver to the control, then a double tap, which presses what VoiceOver is on; waits for the control to
    /// read `next`. A tap that pressed the control by itself is written, and no double tap follows it, which would press
    /// the control again. Throws `PressDidNotTake` when the control never reads `next`.
    @available(iOS 27.0, *)
    private func pressUnderVoiceOver(
        _ label: String,
        becoming next: String,
        in app: XCUIApplication,
        service: XCUIVoiceOverService,
        record: VoiceOverProbeRecord
    ) throws {
        let control = app.buttons[label]
        record.action("tap \(label)") { control.tap() }
        record.speech("currentSpeech after the tap on \(label)") { try service.currentSpeech() }
        if app.buttons[next].waitForExistence(timeout: 1) {
            record.note("the tap on \(label) pressed it by itself")
            return
        }
        record.action("doubleTap \(label)") { control.doubleTap() }
        guard app.buttons[next].waitForExistence(timeout: 10) else {
            throw PressDidNotTake(label: label, lines: record.lines)
        }
    }

    /// Question 83's answer a on the iPhone (B58): while the book is paused its paragraph is marked as the current
    /// location, and while it plays none is. The test plays a book of short paragraphs, presses Pause as a VoiceOver user
    /// does (`pressUnderVoiceOver`), and writes what VoiceOver says by itself as the book rests, then its words for each
    /// paragraph as it walks back through the text to the first, so a run shows how the mark sounds. It asserts that
    /// VoiceOver heard the mark, by itself or on a paragraph, and on one paragraph at most. Then it presses Play, writes
    /// what VoiceOver says as the mark goes, and asserts that VoiceOver, left on the Play / Pause control as a person who
    /// listens leaves it, says nothing more for ten seconds of playing, and no "Current location" from the press on: not
    /// as the mark goes, and not at each paragraph.
    func testThePausedBooksParagraphIsMarkedAndThePlayingBooksIsNot() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment[VoiceOverProbeUITests.probeVariable] == "1", VoiceOverProbeUITests.skipReason
        )
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let record = VoiceOverProbeRecord(place: "formatted-pause", budget: VoiceOverProbeUITests.budget)
        let (app, service) = try playTheFormattedBookUnderVoiceOver(title: Self.pauseTitle, text: Self.pauseText, record: record)
        let lines = { record.lines.joined(separator: "\n") }

        // Paused as a VoiceOver user pauses: what VoiceOver says by itself as the book comes to rest.
        RunLoop.current.run(until: Date().addingTimeInterval(Self.playBeforePauseSeconds))
        try pressUnderVoiceOver("Pause", becoming: "Play", in: app, service: service, record: record)
        let heardAtPause = listen(service, record: record, after: "Pause", for: Self.listenSeconds, every: Self.listenInterval)

        // Back through the text to its first paragraph, each paragraph's words kept.
        var paragraphWords: [Int: String] = [:]
        let first = move(service, record: record, limit: Self.marks.count + 12, backward: true) { words in
            guard let paragraph = Self.paragraph(in: words) else { return false }
            paragraphWords[paragraph] = words
            return paragraph == 0
        }
        XCTAssertNotNil(first, "VoiceOver never walked back to the first paragraph:\n\(lines())")
        let readAsCurrent = paragraphWords
            .filter { $0.value.localizedCaseInsensitiveContains(Self.currentLocationWords) }
            .keys.sorted()
        record.note("paragraphs read as the current location: \(readAsCurrent.map { String($0 + 1) })")
        XCTAssertTrue(
            !readAsCurrent.isEmpty || heardAtPause.contains { $0.localizedCaseInsensitiveContains(Self.currentLocationWords) },
            "VoiceOver never heard the paused book's paragraph marked as the current location:\n\(lines())"
        )
        XCTAssertLessThanOrEqual(readAsCurrent.count, 1, "VoiceOver read more than one paragraph as the current location")

        // Played again: what VoiceOver says as the mark goes, then nothing, while it stays on the control. The lines from
        // the press on are the ones checked for "Current location", so the mark's going counts too: the book plays from it.
        let playing = record.lines.count
        try pressUnderVoiceOver("Play", becoming: "Pause", in: app, service: service, record: record)
        _ = listen(service, record: record, after: "Play", for: Self.listenSeconds, every: Self.listenInterval)
        let control = try XCTUnwrap(
            wordsWhereVoiceOverIs(service, record: record), "VoiceOver's place after Play could not be read:\n\(lines())"
        )
        RunLoop.current.run(until: Date().addingTimeInterval(Self.holdSeconds))
        XCTAssertTrue(app.buttons["Pause"].exists, "The book stopped playing, so its playing was not tested:\n\(app.debugDescription)")
        let heard = record.speech("currentSpeech after \(Int(Self.holdSeconds)) s of playing again") { try service.currentSpeech() }
        XCTAssertEqual(heard, control, "VoiceOver said something by itself while the book played on after its pause")
        XCTAssertEqual(currentLocationLines(in: record, from: playing), [], "VoiceOver said \"Current location\" while the book played")
    }

    // MARK: - The Way to the Text from the Controls (B357)

    /// How long the tests of the way listen as the book opens, before they move VoiceOver.
    static let openingSeconds: TimeInterval = 10

    /// VoiceOver finds the text of a book that opens into the reader, and says each paragraph once.
    func testVoiceOverFindsTheTextOfABookJustOpened() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try walkToTheText { _, _, _ in }
    }

    /// VoiceOver finds the text of a book opened from its row in the Library.
    func testVoiceOverFindsTheTextOfABookOpenedFromTheLibrary() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        try walkToTheText { app, service, record in
            try self.pressUnderVoiceOver(
                app.navigationBars.buttons.element(boundBy: 0), called: "Library",
                until: { app.navigationBars["Library"].exists }, service: service, record: record
            )
            let row = self.button(beginning: Self.pauseTitle, in: app)
            XCTAssertTrue(row.waitForExistence(timeout: Self.patience), app.debugDescription)
            try self.pressUnderVoiceOver(
                row, called: "the book", until: { app.buttons["Where Am I?"].exists }, service: service, record: record
            )
        }
    }

    /// VoiceOver finds the text from the first moment of the opening, as a listener swipes back from Play at once (B389): the
    /// plain text until the page is in, and then the page. After a cold start of the simulator VoiceOver passed over the text
    /// for as long as 25 seconds after the launch.
    func testVoiceOverFindsTheTextFromTheFirstMoment() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "formatted-opening")
        try turnOn(service, record: record)
        _ = try launch(
            sendingBookAt: writeFileToSend(named: "\(Self.pauseTitle).txt", data: Data(Self.pauseText.utf8)),
            arguments: ["-bookContentMode", "formatted"]
        )
        let way = crossTheText(service, record: record, title: Self.pauseTitle, for: 120)
        let lines = record.lines.joined(separator: "\n")
        XCTAssertEqual(way.misses, 0, "VoiceOver passed over the text in \(way.misses) of \(way.crossings) moves across:\n\(lines)")
        XCTAssertTrue(way.foundThePage, "VoiceOver never came to the page:\n\(lines)")
    }

    /// The numbers of the paragraphs that VoiceOver said, in a book whose paragraphs each tell their own ("Skiff is paragraph 19").
    static func numbers(in words: String) -> [Int] {
        words.components(separatedBy: " is paragraph ").dropFirst().compactMap { Int($0.prefix { $0.isNumber }) }
    }

    /// Where VoiceOver is on the reader's screen, by its words.
    private enum Spot: Equatable {
        /// Above the text: on the title or Back.
        case above
        /// In the text, at the paragraph of this number; the plain text begins with the first.
        case text(Int)
        /// On Skip backward, the first control after the text.
        case skipBackward
        /// On Play or a control after it.
        case below

        /// The place `words` tell of; nil when VoiceOver said nothing, or an announcement in place of where it is.
        @MainActor
        init?(_ words: String?) {
            guard let words else { return nil }
            if let number = FormattedTextVoiceOverUITests.numbers(in: words).first {
                self = .text(number)
            } else if words.hasPrefix("Skip backward") {
                self = .skipBackward
            } else if words.hasPrefix("Play") || words.hasPrefix("Skip forward") {
                self = .below
            } else if words.hasSuffix("Heading") || words.hasSuffix("Back button") {
                self = .above
            } else {
                return nil
            }
        }
    }

    /// Moves VoiceOver to and fro across the text's place, between Skip backward and what stands above the text, until it
    /// comes back from Skip backward to the page's last paragraph or `seconds` have passed. Until the page is in, it finds the
    /// plain text; a page that comes in while VoiceOver is above its end is walked through first. It begins as the reader opens,
    /// which takes VoiceOver to Play and has it say the book's `title` there.
    /// - Returns: How often it went across or into the text, how often it found nothing there, and whether VoiceOver is on the
    ///   page's last paragraph now.
    @available(iOS 27.0, *)
    private func crossTheText(
        _ service: XCUIVoiceOverService, record: VoiceOverProbeRecord, title: String, for seconds: TimeInterval
    ) -> (crossings: Int, misses: Int, foundThePage: Bool) {
        let end = Date().addingTimeInterval(min(seconds, record.secondsLeft))
        while Date() < end {
            let words = try? service.currentSpeech().utterance
            if words == title || Spot(words) == .below { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        var spot: Spot? = .below, crossings = 0, misses = 0
        while Date() < end {
            // Back from the controls, and forward from above the text, from any place in it, and from an unknown one.
            let goesBack = spot == .below || spot == .skipBackward
            let words = record.speech(goesBack ? "back" : "forth") {
                try goesBack ? service.moveBackward() : service.moveForward()
            }
            let new = Spot(words)
            switch (spot, new) {
            case (.skipBackward, .above), (.above, .skipBackward):
                crossings += 1
                misses += 1
                record.note("passed over the text, \(misses) of \(crossings) moves across")
            case (.above, .text), (.skipBackward, .text):
                crossings += 1
            default:
                break
            }
            // The plain text is one element, and its words begin with the first paragraph's.
            if spot == .skipBackward, case .text(let number) = new, number > 1 { return (crossings, misses, true) }
            spot = new
        }
        return (crossings, misses, false)
    }

    /// Opens the pause test's book as formatted text, by `open` after the launch, with VoiceOver on from before the launch, as
    /// a listener has it. Then it moves VoiceOver back from Play, as a listener swipes, to the text's last three paragraphs,
    /// and forward to Play again.
    ///
    /// VoiceOver made its list of the reader's elements before the page was there, and nothing told it of the page, so it went
    /// from the controls to the title. Turned on later, it lists the screen anew and finds the text, so a test that turns it on
    /// late can't see the fault. **XCTest asks the page for nothing before the walk**, or VoiceOver says each paragraph twice,
    /// whatever the app does (B356, `docs/developer/testing-voiceover.md`). Pressing a button or a book's row asks nothing of it.
    @available(iOS 27.0, *)
    private func walkToTheText(
        after open: (XCUIApplication, XCUIVoiceOverService, VoiceOverProbeRecord) throws -> Void
    ) throws {
        let (service, record) = try voiceOver(place: "formatted-way")
        let book = try writeFileToSend(named: "\(Self.pauseTitle).txt", data: Data(Self.pauseText.utf8))
        try turnOn(service, record: record)
        let app = try launch(sendingBookAt: book, arguments: ["-bookContentMode", "formatted"])
        // What VoiceOver says by itself, for a person to read: the notice of the page must add nothing.
        func listenToTheOpening() {
            for phrase in phrases(service, record: record, for: Self.openingSeconds, every: 0.1) {
                record.note("as the book opens: \"\(phrase.words)\"")
            }
        }
        listenToTheOpening()
        try open(app, service, record)
        listenToTheOpening()

        let way = crossTheText(service, record: record, title: Self.pauseTitle, for: 60)
        let back = (1...2).compactMap { step in record.speech("back \(step)") { try service.moveBackward() } }
        let forth = (1...4).compactMap { step in record.speech("forth \(step)") { try service.moveForward() } }
        let lines = record.lines.joined(separator: "\n")
        XCTAssertEqual(way.misses, 0, "VoiceOver passed over the text:\n\(lines)")
        XCTAssertEqual(back.compactMap { Self.paragraph(in: $0) }, [18, 17], "VoiceOver didn't go back through the text:\n\(lines)")
        XCTAssertEqual(forth.last?.hasPrefix("Play"), true, "The way back from the text didn't lead to Play:\n\(lines)")
        let twice = (back + forth).filter { $0.components(separatedBy: " is paragraph ").count > 2 }
        XCTAssertEqual(twice, [], "VoiceOver said a paragraph twice:\n\(lines)")
    }

    // MARK: - Paragraphs Parted by Line Breaks

    /// The page's file name, without the extension.
    static let breaksTitle = "VoiceOver Line Breaks Sample"

    /// Eight paragraphs: 1 and 8 each in a `p` of its own, 2 to 4 and 6 to 7 parted by line breaks alone, and 5 of three lines.
    static let breaksPage = """
    <html><head><title>Line Breaks</title></head><body>
    <p>Alder is paragraph 1, by itself.</p>
    <p>Birch is paragraph 2.<br><br>Cedar is paragraph 3.<br><br>Damson is paragraph 4.</p>
    <p>Elder is paragraph 5,<br>with a second line<br>and a third.</p>
    <p>Fir is paragraph 6.<br><br><br>Gorse is paragraph 7.</p>
    <p>Hazel is paragraph 8, by itself.</p>
    </body></html>
    """

    /// VoiceOver stops once at each paragraph, also where a book parts several with line breaks in one `p`, and says that one
    /// alone. The page makes each an element of its own (`FormattedTextScript`). The lines inside a paragraph stay stops of
    /// their own, as a poem's do (`tellOfSwipes`). XCTest asks the page for nothing, as above.
    func testVoiceOverStopsOnceAtParagraphsPartedByLineBreaks() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "formatted-breaks")
        let book = try writeFileToSend(named: "\(Self.breaksTitle).html", data: Data(Self.breaksPage.utf8))
        try turnOn(service, record: record)
        _ = try launch(sendingBookAt: book, arguments: ["-bookContentMode", "formatted"])
        _ = phrases(service, record: record, for: Self.openingSeconds, every: 0.1)

        // Back from Play to the last paragraph, once the page is in, then over the rest of the text to the title, and forward
        // again. The fifth paragraph's lines come last first on the way back, and only its first one has the number.
        let way = crossTheText(service, record: record, title: Self.breaksTitle, for: 60)
        let stops = [1, 2, 3, 4, 5, nil, nil, 6, 7, 8].map { number in number.map { [$0] } ?? [] }
        let back = (1...stops.count).compactMap { step in record.speech("back \(step)") { try service.moveBackward() } }
        let forth = (1...stops.count).compactMap { step in record.speech("forth \(step)") { try service.moveForward() } }
        let lines = record.lines.joined(separator: "\n")
        XCTAssertTrue(way.foundThePage && way.misses == 0, "VoiceOver didn't come to the page:\n\(lines)")
        XCTAssertEqual(
            back.map(Self.numbers), stops.dropLast().reversed() + [[]], "One stop for each paragraph and line, back:\n\(lines)"
        )
        XCTAssertEqual(forth.map(Self.numbers), stops, "One stop for each paragraph and line, forward:\n\(lines)")
    }

    // MARK: - The Book's Structure (FR78's Phase 3)

    /// The structure test's book, its file's name without the extension.
    static let structureTitle = "VoiceOver Structure Sample"

    /// The structure test's book: a Markdown file with a list holding emphasis, a task list, a list numbered from 3, a
    /// table with a header row, a quotation, and code, each after a paragraph that says what follows, so the log shows
    /// where each move landed. Its last paragraph ends the walk (`structureEnd`).
    static let structureText = """
    Structure sample opens here.

    Bullets follow.

    - Apples in a *bowl*
    - Pears on a shelf

    Tasks follow.

    - [x] Pack the tent
    - [ ] Buy the stove

    Steps follow.

    3. Third step
    4. Fourth step

    A table follows.

    | Name | Port |
    | --- | --- |
    | Ada | 22 |
    | Grace | 80 |

    > A quoted line.

        let a = 1

    \(structureEnd)

    """

    /// The words of the structure book's last paragraph, where the walk stops.
    static let structureEnd = "Structure sample ends here."

    /// The words each part of the structure book begins with: VoiceOver must read every one on its way to the end.
    static let structureParts = ["Apples", "Pears", "Pack the tent", "Buy the stove", "Third step", "Name", "Ada", "Grace",
                                 "A quoted line", "let a = 1"]

    /// The most moves the structure test makes: the reader's controls above the text, then about 30 stops in the text
    /// (each paragraph, list item, checkbox, and table cell), with room to spare.
    static let structureMoves = 50

    /// FR78 phase 3's "to try", on GitHub: VoiceOver walks the formatted text of a book with lists, a task list, a table,
    /// a quotation, and code, from the reader's top to the book's last paragraph, and each move's words are written as
    /// `VOPROBE formatted-structure` lines, so a run shows what VoiceOver says for each list, item, checkbox, and table
    /// cell. The book is never played, so the test makes no sound and VoiceOver has no "Current location" to say. It
    /// asserts only that VoiceOver reached every part and the end: the words themselves are for a person to read.
    func testVoiceOverReadsTheBooksListsAndTable() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment[VoiceOverProbeUITests.probeVariable] == "1", VoiceOverProbeUITests.skipReason
        )
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let record = VoiceOverProbeRecord(place: "formatted-structure", budget: VoiceOverProbeUITests.budget)
        let service = XCUIDevice.shared.voiceOverService
        try XCTSkipIf(service.isEnabled, VoiceOverProbeUITests.alreadyOnReason)
        let book = try writeFileToSend(named: "\(Self.structureTitle).md", data: Data(Self.structureText.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book)
        try press(try showTextAsButton(in: app), expecting: "Formatted text", in: app)
        XCTAssertTrue(
            app.webViews.firstMatch.staticTexts.firstMatch.waitForExistence(timeout: Self.patience),
            "The formatted text holds no words:\n\(app.debugDescription)"
        )
        turnVoiceOverOffAtTheEnd(service, record: record)
        guard record.action("enable", { try service.enable() }) else {
            throw VoiceOverDidNotStart(lines: record.lines)
        }

        // Every move's words, from the reader's top through the text, until the book's last paragraph.
        var heard: [String] = []
        let end = move(service, record: record, limit: Self.structureMoves) { words in
            heard.append(words)
            return words.contains(Self.structureEnd)
        }
        let lines = record.lines.joined(separator: "\n")
        XCTAssertNotNil(end, "VoiceOver never reached the book's last paragraph:\n\(lines)")
        let missed = Self.structureParts.filter { part in !heard.contains { $0.contains(part) } }
        XCTAssertEqual(missed, [], "VoiceOver passed over parts of the book:\n\(lines)")
    }
}
