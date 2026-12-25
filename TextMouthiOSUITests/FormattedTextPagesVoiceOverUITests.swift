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

    /// The skips from inside the text, the book paused.
    func testVoiceOverGoesAlongWithSkipsPaused() throws {
        try tryTheMoves([.forward, .back, .quick], playing: false)
    }

    /// The skips from inside the text, the book playing.
    func testVoiceOverGoesAlongWithSkipsPlaying() throws {
        try tryTheMoves([.forward, .back, .quick], playing: true)
    }

    /// Go to Page from inside the text, the book paused. Apart from the skips, so that a fault of the sheet's costs them no try.
    func testVoiceOverGoesAlongWithGoToPagePaused() throws {
        try tryTheMoves([.goToPage], playing: false)
    }

    /// Go to Page from inside the text, the book playing.
    func testVoiceOverGoesAlongWithGoToPagePlaying() throws {
        try tryTheMoves([.goToPage], playing: true)
    }

    /// Next page and Previous page, which move only the text shown: on through the book, a page back for every two.
    func testVoiceOverGoesToTheFirstParagraphOfTheNextAndThePreviousPage() throws {
        try tryTheMoves([.nextPage, .nextPage, .previousPage], playing: false)
    }

    /// One launch of the moves: what each of its steps needs.
    @available(iOS 27.0, *)
    @MainActor
    private final class Launch {
        let app: XCUIApplication
        let service: XCUIVoiceOverService
        let record: VoiceOverProbeRecord
        /// Where the app notes each key that reaches it, and where it copies its log.
        let keys: URL, log: URL
        /// The notes of either folder that have been read.
        var readKeys = Set<URL>(), readLog = Set<URL>()

        init(app: XCUIApplication, service: XCUIVoiceOverService, record: VoiceOverProbeRecord, keys: URL, log: URL) {
            (self.app, self.service, self.record, self.keys, self.log) = (app, service, record, keys, log)
        }
    }

    /// Goes through `moves`, one after another and again, for as long as the launch has time. After each, VoiceOver must be
    /// on the first paragraph of the page asked for or on the paragraph the skip came to, must have said that one, and no
    /// other paragraph on its way, and must have landed in the text once.
    ///
    /// A try takes 6 to 10 seconds on GitHub's Mac and a launch has about 140 for them, so no test has more than three moves.
    /// VoiceOver speaks at its usual rate: the simulator's takes no key for a faster one.
    private func tryTheMoves(_ moves: [Move], playing: Bool) throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "formatted-moves")
        let state = playing ? "playing" : "paused"
        let book = try writeFileToSend(named: "VoiceOver Moves Sample.txt", data: Data(Self.pairsText.utf8))
        let keys = try noteFolder(), log = try noteFolder()
        let app = try launchIntoTheReader(sendingBookAt: book, environment: [
            "TEXTMOUTH_UI_KEYS": keys.path, "TEXTMOUTH_UI_LOG": log.path, "TEXTMOUTH_TRACE_LOG": "1",
        ])
        let launch = Launch(app: app, service: service, record: record, keys: keys, log: log)
        try showFormattedText(byPage: true, in: app)
        if playing { try pressPlay(in: app) }
        try turnOn(service, record: record)
        /// VoiceOver's words where it is, the paragraph they name, and the paragraph the latest skip or Go to Page came to.
        var words = record.moveForward(service, untilWordsBegin: "Leaf ", limit: 12), on = Self.leaf(in: words), spoken = 1
        XCTAssertNotNil(on, "VoiceOver never came into the text")
        _ = try focusLines(of: launch)
        var tries: [Move: Int] = [:], failures: [String] = []
        /// Writes the counts, by which three launches are added up.
        func noteTheCounts() {
            let counts = Move.allCases.filter(moves.contains).map { "\($0.rawValue) \(tries[$0] ?? 0)" }.joined(separator: ", ")
            record.note("\(state): tries: \(counts); wrong: \(failures.count)")
        }
        while record.secondsLeft > Self.lastReadingSeconds {
            for move in moves where record.secondsLeft > Self.lastReadingSeconds {
                if on == nil {
                    // A try that lost VoiceOver costs the next one nothing: the commands take it along only from inside the text.
                    record.note("VoiceOver is brought back into the text")
                    words = record.moveBackward(service, untilWordsBegin: "Leaf ", limit: 6)
                        ?? record.moveForward(service, untilWordsBegin: "Leaf ", limit: 12)
                    on = Self.leaf(in: words)
                }
                let page = leafShown(in: app).map { ($0 + 1) / 2 } ?? 1
                // Far from the last page, and another page each time.
                let asked = page > Self.pageCount / 2 ? 3 + (tries[.goToPage] ?? 0) : page + 5
                let before = on
                let press = try make(move, askingFor: asked, in: launch)
                let phrases = self.phrases(service, record: record, for: 2.5, every: 0.1)
                // Read before VoiceOver is moved to find its place, which lands it again.
                let lines = try focusLines(of: launch).filter { $0.at >= press.at.timeIntervalSince1970 }
                // Until VoiceOver says something new, the service still gives the words from before.
                let said = phrases.compactMap { Self.leaf(in: $0.words) }.drop { $0 == before }
                if move == .goToPage, app.textFields["Page"].exists {
                    throw VoiceOverTestStopped(what: "Go to Page stayed open after \(asked)", lines: record.lines)
                }
                let stoodOn = words
                words = place(of: service, record: record)
                let now = Self.leaf(in: words)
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
                // VoiceOver says a paragraph each time it lands on it. Presses further apart than the app waits for the next one
                // may land one by one, and a sheet that closes may put VoiceOver back where it was first.
                let landings = lines.filter { $0.text.hasSuffix("by=point") && !$0.text.contains("block=-1") }.count
                let isOnce = press.apart > 0.5 || (said.count == 1 && (landings == 1 || move == .goToPage))
                let isOnThePage = shown.map { now == $0 || now == $0 + 1 } ?? false
                // Back to the start of the very paragraph VoiceOver is on, it stays there and says nothing.
                let stayed = playing && move == .back && said.isEmpty && now == before
                let isRight = now.map(right.contains) == true && isOnThePage && (stayed || (said.last == now && isOnce))
                tries[move, default: 0] += 1
                let outcome = "on \(now.map(String.init) ?? "nothing"), right is \(right), said \(Array(said)), landed \(landings) times"
                record.note(
                    "try \(state) \(move.rawValue): \(isRight ? "right" : "WRONG"), from \(before ?? 0), \(outcome), "
                        + "page begins with \(shown ?? 0), presses \(VoiceOverProbeRecord.seconds(press.apart)) s apart"
                )
                // Everything in the order it happened, from the command's last press on.
                record.note("  stood on \"\(stoodOn ?? "")\"")
                let heard = phrases.map { (at: $0.heard.timeIntervalSince1970, text: "said \"\($0.words)\", the last words in \($0.answers) answers") }
                for line in (heard + lines.map { (at: $0.at, text: "app \($0.text)") }).sorted(by: { $0.at < $1.at }) {
                    record.note("  +\(VoiceOverProbeRecord.seconds(line.at - press.at.timeIntervalSince1970)) s: \(line.text)")
                }
                record.note("  stands on \"\(words ?? "")\"")
                if !isRight { failures.append("\(state), \(move.rawValue): \(outcome)") }
                guard app.webViews.firstMatch.exists else {
                    noteTheCounts()
                    throw VoiceOverTestStopped(what: "\(move.rawValue) left the reader for \(screen(of: app))", lines: record.lines)
                }
                on = now
                // Where VoiceOver didn't go along, the speech has moved all the same.
                if move != .nextPage, move != .previousPage { spoken = isRight ? now ?? spoken : right.lowerBound }
            }
        }
        noteTheCounts()
        XCTAssertEqual(failures, [], "VoiceOver did not go along")
        XCTAssertGreaterThanOrEqual(moves.map { tries[$0] ?? 0 }.min() ?? 0, 3, "Too few tries: three launches need eight of each")
    }

    /// The title of the screen in front, for a test that finds itself out of the reader.
    private func screen(of app: XCUIApplication) -> String {
        Self.snapshot(of: app.navigationBars.firstMatch)?.identifier ?? "a screen without a title"
    }

    /// What the app has logged of VoiceOver's focus since the last asking, oldest first, each line with its seconds since 1970:
    /// `FORMATTED_FOCUS block=2` is the page's own focus on a paragraph, `by=point` a landing of VoiceOver's (-1 on a page's
    /// button), `outside` one beside the text, and `VOICEOVER_NOT_FOLLOWED` a request VoiceOver didn't follow.
    @available(iOS 27.0, *)
    private func focusLines(of launch: Launch) throws -> [(at: TimeInterval, text: String)] {
        try newNotes(in: launch.log, since: &launch.readLog)
            .filter { $0.contains("FORMATTED_FOCUS") || $0.contains("VOICEOVER_NOT_FOLLOWED") }
            .compactMap { line in
                let parts = line.split(separator: " ", maxSplits: 1)
                return parts.count == 2 ? TimeInterval(parts[0]).map { (at: $0, text: String(parts[1])) } : nil
            }
            .sorted { $0.at < $1.at }
    }

    /// Makes `move` as a VoiceOver user does: a skip and Go to Page by their keys, a page by its button in the text. Returns
    /// when its last press began, and the longest time between two presses of a key, in seconds.
    @available(iOS 27.0, *)
    private func make(_ move: Move, askingFor page: Int, in launch: Launch) throws -> (at: Date, apart: TimeInterval) {
        let app = launch.app
        /// Presses `key` `count` times, each by `press` and `pause` seconds apart at least, writes what reached the app, and stops
        /// the test when that was another key: nothing after it would mean anything.
        func skip(
            _ key: String, _ count: Int, pause: TimeInterval = 0, press: () throws -> Void
        ) throws -> (at: Date, apart: TimeInterval) {
            _ = try newNotes(in: launch.keys, since: &launch.readKeys)
            var last = Date(), longest: TimeInterval = 0
            for number in 1...count {
                if number > 1 { RunLoop.current.run(until: Date().addingTimeInterval(pause)) }
                let now = Date()
                if number > 1 { longest = max(longest, now.timeIntervalSince(last)) }
                last = now
                try press()
            }
            // The app notes a key once it has taken it.
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            let met = try newNotes(in: launch.keys, since: &launch.readKeys)
            launch.record.note("\(key), pressed \(count) times, reached the app \(met.count) times, as \(met)")
            guard met.allSatisfy({ $0.hasPrefix("\(key): ") }) else {
                throw VoiceOverTestStopped(
                    what: "\(key) reached the app as another key, and it is now at \(screen(of: app))", lines: launch.record.lines
                )
            }
            return (last, longest)
        }
        switch move {
        case .forward: return try skip("L", 1) { app.typeKey("l", modifierFlags: []) }
        case .back: return try skip("J", 2, pause: 0.45) { app.typeKey("j", modifierFlags: []) }
        // `typeKey` waits half a second for the app after each press, as long as the app waits for a next one.
        case .quick: return try skip("L", 3) { try pressHardwareKey(.keyboardL, called: "L") }
        case .goToPage:
            _ = try newNotes(in: launch.keys, since: &launch.readKeys)
            app.typeKey("g", modifierFlags: [.command, .option])
            let field = app.textFields["Page"]
            guard field.appears(within: 15) else {
                let met = try newNotes(in: launch.keys, since: &launch.readKeys)
                throw VoiceOverTestStopped(what: "Go to Page opened no field; its key reached the app as \(met)", lines: launch.record.lines)
            }
            // The page it proposes goes first. Not by Command-A: the simulator can lose a key as its own keyboard goes away.
            let number = String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "\(page)"
            try type(number, into: field, named: "Page field", in: app)
            let asked = Date()
            try type("\n", into: field, named: "Page field", in: app)
            return (asked, 0)
        case .nextPage, .previousPage:
            return (try turnThePage(forward: move == .nextPage, in: launch), 0)
        }
    }

    /// Goes to the page's Next page or Previous page as a listener does, by swipes from the paragraph VoiceOver is on, and
    /// presses it with a double tap. Returns when the double tap began.
    ///
    /// Not by a tap on the button: VoiceOver's landing scrolls the page, and XCTest took a button's place from before the
    /// scrolling once in fourteen presses, 38 points off. The tap then landed on nothing, and the double tap pressed a button
    /// VoiceOver wasn't on.
    @available(iOS 27.0, *)
    private func turnThePage(forward: Bool, in launch: Launch) throws -> Date {
        let (app, service, record) = (launch.app, launch.service, launch.record)
        let name = forward ? "Next page" : "Previous page"
        let reached = forward
            ? record.moveForward(service, untilWordsBegin: name, limit: 4)
            : record.moveBackward(service, untilWordsBegin: name, limit: 4)
        guard reached != nil else { throw VoiceOverTestStopped(what: "VoiceOver's moves never came to \(name)", lines: record.lines) }
        let button = app.webViews.firstMatch.buttons[name]
        var frame = button.frame, isStill = false
        Self.repeatUntil(isStill, atMost: 20) {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            let now = button.frame
            (isStill, frame) = (now == frame, now)
        }
        record.note("\(name) is at \(frame)\(isStill ? "" : ", still moving")")
        let first = leafShown(in: app)
        let asked = Date()
        try doubleTapUnderVoiceOver(button, called: name, until: { self.leafShown(in: app).map { $0 != first } ?? false }, record: record)
        return asked
    }
}
