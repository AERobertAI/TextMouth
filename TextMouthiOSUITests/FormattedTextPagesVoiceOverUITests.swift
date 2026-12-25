import XCTest

/// Where VoiceOver is before and after the iPhone's formatted text shows another page of the book (FR95), driven as
/// `FormattedTextVoiceOverUITests` drives it and by the same rule: **the tests turn VoiceOver on**, so each skips unless a run
/// sent by hand asked for it on a GitHub runner, and the end of each turns it off.
///
/// TextMouth asks VoiceOver for nothing when the speech turns a page, and for one landing after a command of the listener's.
/// Every turn or command is one try, written as a `VOPROBE formatted-page-turn` or `VOPROBE formatted-moves` line, with
/// VoiceOver's place before it and after it. Sixty tries without a failure rule out what happens once in twenty times
/// (`docs/developer/testing-voiceover.md`, "A run that settles its question"). One launch has no time for so many, so each
/// test is run in three launches and the summary lines' counts are added up; a launch with fewer than a third of its tries
/// fails.
final class FormattedTextPagesVoiceOverUITests: TextMouthUITestCase {
    /// How many pages the book has: more than a test turns.
    static let pageCount = 90

    /// The book: a paragraph a page, which takes the usual voice two or three seconds. A form feed begins each page after the
    /// first.
    static let text = (1...pageCount).map { "Leaf \($0) is one short page of this book." }.joined(separator: "\n\n\u{0C}") + "\n"

    /// The most tries one launch makes, if its time allows: with three launches, more than any test needs.
    static let mostTries = 30

    /// The seconds of the probe's budget (`VoiceOverProbeRecord.secondsLeft`) that are kept from the tries for the last
    /// reading of VoiceOver's place.
    static let lastReadingSeconds: TimeInterval = 15

    /// Finds the paragraphs of the test's books.
    static let isLeaf = NSPredicate(format: "label BEGINSWITH %@", "Leaf ")

    /// The number of the paragraph whose words `words` hold, which is also its page's in a book of a paragraph a page, or nil.
    static func leaf(in words: String?) -> Int? {
        guard let words, let start = words.range(of: "Leaf ") else { return nil }
        return Int(words[start.upperBound...].prefix { $0.isNumber })
    }

    /// The first paragraph the formatted text shows; nil while none is there. Read by one snapshot, since the page
    /// may turn at any moment and asking a paragraph that has just gone for its label fails the test.
    private func leafShown(in app: XCUIApplication) -> Int? {
        let words = app.webViews.firstMatch.staticTexts.matching(Self.isLeaf).firstMatch
        return Self.leaf(in: Self.snapshot(of: words)?.label)
    }

    /// Opens the book with its formatted text shown one page at a time.
    private func openTheBook() throws -> XCUIApplication {
        let book = try writeFileToSend(named: "VoiceOver Pages Sample.txt", data: Data(Self.text.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book)
        try showFormattedText(byPage: true, in: app)
        XCTAssertEqual(leafShown(in: app), 1)
        return app
    }

    /// VoiceOver's words where it is now, read by a move back and a move forward again, as nothing tells them without a
    /// move once VoiceOver has said something else.
    @available(iOS 27.0, *)
    private func place(of service: XCUIVoiceOverService, record: VoiceOverProbeRecord) -> String? {
        record.speech("moveBackward to read VoiceOver's place") { try service.moveBackward() }
        return record.speech("moveForward to read VoiceOver's place") { try service.moveForward() }
    }

    /// The page turned by the speech: VoiceOver, on a button under the text, stays there and says nothing as page after page
    /// turns, since nothing moves VoiceOver unasked. (While VoiceOver is in the text, no page turns.)
    func testVoiceOverStaysOnItsButtonAsTheSpeechTurnsThePages() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "formatted-page-turn")
        let app = try openTheBook()
        try pressPlay(in: app)
        try turnOn(service, record: record)
        let control = VoiceOverProbeUITests.focusControl
        record.action("tap \(control)") { app.buttons[control].tap() }
        let before = try XCTUnwrap(place(of: service, record: record), "VoiceOver's place could not be read")
        XCTAssertTrue(before.hasPrefix(control), "VoiceOver is not on \(control) but on \(before)")
        // The button's own words, its hint among them, which VoiceOver may say a moment later. Words of the text are never
        // the button's, though a page turns meanwhile.
        let own = Set(listen(service, record: record, after: "coming to \(control)", for: 4, every: 0.5) + [before])
            .filter { !$0.contains("Leaf") && !$0.contains("page break") }

        var turns = 0
        var shown = leafShown(in: app)
        var saidAtATurn: [String] = []
        while turns < Self.mostTries, record.secondsLeft > Self.lastReadingSeconds {
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            let words = record.speech("currentSpeech with page \(shown ?? 0) shown") { try service.currentSpeech() }
            if let words, !own.contains(words) { saidAtATurn.append("page \(shown ?? 0): \(words)") }
            guard let now = leafShown(in: app), now != shown else { continue }
            turns += 1
            record.note("try \(turns): speech turned page \(shown ?? 0) to page \(now)")
            shown = now
        }
        let after = place(of: service, record: record)
        record.note("\(turns) turns by the speech: before them VoiceOver was on \(before), after them on \(after ?? "nothing")")
        XCTAssertTrue(app.buttons["Pause"].exists, "The book stopped playing, so fewer pages turned:\n\(app.debugDescription)")
        XCTAssertGreaterThanOrEqual(turns, 20, "Too few pages turned: three launches need sixty")
        XCTAssertEqual(saidAtATurn, [], "VoiceOver spoke by itself as pages turned")
        XCTAssertEqual(after, before, "VoiceOver left its button as pages turned")
    }

    // MARK: - The Listener's Commands

    /// The moves' book: two paragraphs a page, so that a page's first paragraph is not its last, and each a sentence that
    /// takes the app's voice several seconds, so that speech is still in it as VoiceOver lands.
    static let pairsText = (1...pageCount).map { page in
        [2 * page - 1, 2 * page]
            .map { "Leaf \($0) tells how the ferry went out at noon with the post and came home again at four with wet nets." }
            .joined(separator: "\n\n")
    }.joined(separator: "\n\n\u{0C}") + "\n"

    /// The commands that bring VoiceOver along. Skip back is two presses, a skip apart, since
    /// the first one goes only to the start of the sentence that plays.
    private enum Move: String, CaseIterable {
        case forward = "skip forward", back = "skip back twice", quick = "three quick skips"
        case goToPage = "Go to Page", nextPage = "Next page", previousPage = "Previous page"
    }

    /// The skips and Go to Page, which move the speech.
    private static let speechMoves = [Move.forward, .back, .quick, .goToPage]

    /// The skips and Go to Page from inside the text, the book paused.
    func testVoiceOverGoesAlongWithSkipsAndGoToPagePaused() throws {
        try tryTheMoves(Self.speechMoves, playing: false)
    }

    /// The skips and Go to Page from inside the text, the book playing.
    func testVoiceOverGoesAlongWithSkipsAndGoToPagePlaying() throws {
        try tryTheMoves(Self.speechMoves, playing: true)
    }

    /// Next page and Previous page, which move only the text shown: on through the book, a page back for every two.
    func testVoiceOverGoesToTheFirstParagraphOfTheNextAndThePreviousPage() throws {
        try tryTheMoves([.nextPage, .nextPage, .previousPage], playing: false)
    }

    /// Goes through `moves`, one after another and again, for as long as the launch has time, with VoiceOver at its
    /// fastest rate. After each, VoiceOver must be on the first paragraph of the page asked for or on the paragraph the
    /// skip came to, must have said that one, and no other paragraph on its way.
    ///
    /// A try takes 6 to 10 seconds on GitHub's Mac and a launch has about 140 for them, so no test has more than four moves.
    private func tryTheMoves(_ moves: [Move], playing: Bool) throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "formatted-moves")
        let state = playing ? "playing" : "paused"
        let book = try writeFileToSend(named: "VoiceOver Moves Sample.txt", data: Data(Self.pairsText.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book)
        try showFormattedText(byPage: true, in: app)
        if playing { try pressPlay(in: app) }
        try turnOn(service, record: record)
        let rate = speakAtTheFastestRate(service, record: record, in: app)
        /// The paragraph VoiceOver is on, and the one the latest skip or Go to Page came to.
        var on = Self.leaf(in: record.moveForward(service, untilWordsBegin: "Leaf ", limit: 12)), spoken = 1
        XCTAssertNotNil(on, "VoiceOver never came into the text")
        var tries: [Move: Int] = [:], failures: [String] = []
        while record.secondsLeft > Self.lastReadingSeconds, on != nil {
            for move in moves where record.secondsLeft > Self.lastReadingSeconds {
                let page = leafShown(in: app).map { ($0 + 1) / 2 } ?? 1
                // Far from the last page, and another page each time.
                let asked = page > Self.pageCount / 2 ? 3 + (tries[.goToPage] ?? 0) : page + 5
                let before = on
                let apart = try make(move, askingFor: asked, in: app, service: service, record: record)
                // Until VoiceOver says something new, the service still gives the words from before.
                let said = listen(service, record: record, after: move.rawValue, for: 2.5, every: 0.1)
                    .compactMap { Self.leaf(in: $0) }.drop { $0 == before }
                let now = Self.leaf(in: place(of: service, record: record))
                let shown = leafShown(in: app)
                /// Where VoiceOver may be now.
                let right: ClosedRange<Int>
                switch move {
                case .nextPage: right = 2 * page + 1...2 * page + 1
                case .previousPage: right = 2 * page - 3...2 * page - 3
                case .goToPage: right = 2 * asked - 1...2 * asked - 1
                // The speech has gone on by itself since the last command, by a paragraph or more.
                case _ where playing: right = move == .back ? max(1, spoken - 2)...spoken + 6 : spoken + 1...spoken + 9
                case .forward: right = spoken + 1...spoken + 1
                case .back: right = max(1, spoken - 2)...max(1, spoken - 2)
                // A press too soon after the one before it is no skip.
                case .quick: right = spoken + 1...spoken + 3
                }
                // Presses further apart than the app waits for the next one may land one by one.
                let isOneLanding = Set(said).count == 1 || apart > 0.5
                let isOnThePage = shown.map { now == $0 || now == $0 + 1 } ?? false
                // Back to the start of the very paragraph VoiceOver is on, it stays there and says nothing.
                let stayed = playing && move == .back && said.isEmpty && now == before
                let isRight = now.map(right.contains) == true && isOnThePage && (stayed || (said.last == now && isOneLanding))
                tries[move, default: 0] += 1
                record.note(
                    "try \(state) \(move.rawValue): \(isRight ? "right" : "WRONG"), from \(before ?? 0) to \(now.map(String.init) ?? "nothing"), "
                        + "right is \(right), said \(Array(said)), page begins with \(shown ?? 0), presses \(String(format: "%.2f", apart)) s apart"
                )
                if !isRight { failures.append("\(state), \(move.rawValue): on \(now.map(String.init) ?? "nothing"), not \(right), said \(Array(said))") }
                on = now
                if let now, move != .nextPage, move != .previousPage { spoken = now }
            }
        }
        let counts = Move.allCases.filter(moves.contains).map { "\($0.rawValue) \(tries[$0] ?? 0)" }.joined(separator: ", ")
        record.note("\(state): tries: \(counts); wrong: \(failures.count); at \(rate)")
        XCTAssertEqual(failures, [], "VoiceOver did not go along")
        XCTAssertGreaterThanOrEqual(moves.map { tries[$0] ?? 0 }.min() ?? 0, 3, "Too few tries: three launches need eight of each")
    }

    /// Makes `move` as a VoiceOver user does: a skip and Go to Page by their keys, a page by its button in the text. Returns
    /// the longest time between two presses of a key, in seconds.
    @available(iOS 27.0, *)
    private func make(
        _ move: Move, askingFor page: Int, in app: XCUIApplication, service: XCUIVoiceOverService, record: VoiceOverProbeRecord
    ) throws -> TimeInterval {
        /// Presses `key` `count` times, `pause` seconds apart at least.
        func press(_ key: String, _ count: Int, pause: TimeInterval = 0) -> TimeInterval {
            var last = Date(), longest: TimeInterval = 0
            for press in 1...count {
                if press > 1 { RunLoop.current.run(until: Date().addingTimeInterval(pause)) }
                app.typeKey(key, modifierFlags: [])
                if press > 1 { longest = max(longest, Date().timeIntervalSince(last)) }
                last = Date()
            }
            return longest
        }
        switch move {
        case .forward: return press("l", 1)
        case .back: return press("j", 2, pause: 0.45)
        case .quick: return press("l", 3)
        case .goToPage:
            app.typeKey("g", modifierFlags: [.command, .option])
            let field = app.textFields["Page"]
            guard field.appears(within: Self.patience) else {
                throw VoiceOverTestStopped(what: "Go to Page opened no field", lines: record.lines)
            }
            app.typeKey("a", modifierFlags: .command)
            app.typeText("\(page)\n")
            XCTAssertTrue(field.waitForNonExistence(timeout: Self.patience), "Go to Page stayed open")
        case .nextPage, .previousPage:
            let name = move == .nextPage ? "Next page" : "Previous page"
            let first = leafShown(in: app)
            try pressUnderVoiceOver(
                app.webViews.firstMatch.buttons[name], called: name, until: { self.leafShown(in: app).map { $0 != first } ?? false },
                service: service, record: record
            )
        }
        return 0
    }

    /// Raises VoiceOver's speaking rate as far as it goes, by the keys a listener with a keyboard has for it, as the Mac's focus
    /// bench does: with VoiceOver's two keys, Command and Shift held, Right Arrow goes to the voice's next setting and Up Arrow
    /// raises it. The test's end lowers it again. Whether the simulator's VoiceOver takes these keys is not known, so the record
    /// has every answer, and the rate is returned for the summary: at the usual one the tries count as they are.
    @available(iOS 27.0, *)
    private func speakAtTheFastestRate(_ service: XCUIVoiceOverService, record: VoiceOverProbeRecord, in app: XCUIApplication) -> String {
        /// Presses `arrow` with those keys and returns what VoiceOver says to it, once it has had time to.
        @MainActor func answer(to arrow: XCUIKeyboardKey) -> String {
            app.typeKey(arrow, modifierFlags: [.control, .option, .command, .shift])
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            return record.speech("currentSpeech after a speech setting's key") { try service.currentSpeech() } ?? ""
        }
        guard Self.repeatUntil(answer(to: .rightArrow).localizedCaseInsensitiveContains("rate"), atMost: 8, step: {}) else {
            return "the usual rate (VoiceOver named no rate at its keys)"
        }
        var last = "", raised = 0
        while raised < 20, case let words = answer(to: .upArrow), words != last {
            last = words
            raised += 1
        }
        addTeardownBlock { @MainActor in
            for _ in 0..<raised { app.typeKey(.downArrow, modifierFlags: [.control, .option, .command, .shift]) }
        }
        return "the rate raised \(raised) times, to \"\(last)\""
    }
}
