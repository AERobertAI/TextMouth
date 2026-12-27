import XCTest

/// Where VoiceOver is before and after the iPhone's formatted text shows another page of the book (FR95), driven as
/// `FormattedTextVoiceOverUITests` drives it and by the same rule: **the tests turn VoiceOver on**, so each skips unless a run
/// sent by hand asked for it on a GitHub runner, and the end of each turns it off. `FormattedTextSkipsVoiceOverUITests`, below,
/// holds the skips.
///
/// TextMouth asks VoiceOver for nothing when the speech turns a page, and for one landing after a command of the listener's.
/// Every turn or command is one try, written as a `VOPROBE formatted-page-turn` or `VOPROBE formatted-moves` line, with
/// VoiceOver's place before it and after it. Sixty tries without a failure rule out what happens once in twenty times
/// (`docs/developer/testing-voiceover.md`, "A run that settles its question"). One launch has no time for so many, so each
/// test is run in three launches and the summary lines' counts are added up; a launch with fewer than a third of its tries
/// fails.
final class FormattedTextPagesVoiceOverUITests: TextMouthUITestCase {
    /// The book: a paragraph a page, which takes the usual voice two or three seconds. A form feed begins each page after the
    /// first.
    static let text = (1...Leaves.pageCount).map { "Leaf \($0) is one short page of this book." }.joined(separator: "\n\n\u{0C}") + "\n"

    /// Opens the book with its formatted text shown one page at a time.
    private func openTheBook() throws -> XCUIApplication {
        let book = try writeFileToSend(named: "VoiceOver Pages Sample.txt", data: Data(Self.text.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book)
        try showFormattedText(byPage: true, in: app)
        XCTAssertEqual(leafShown(in: app), 1)
        return app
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
        while turns < Leaves.mostTries, record.secondsLeft > Leaves.lastReadingSeconds {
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

    /// The page turned by a skip while VoiceOver is on a control: moved back from there, VoiceOver finds the new page's paragraph
    /// (B357).
    func testVoiceOverFindsThePageThatASkipFromTheControlsTurnedTo() throws {
        try requireSound("A skip by its key")
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "formatted-way-pages")
        let app = try openTheBook()
        try turnOn(service, record: record)
        let control = VoiceOverProbeUITests.focusControl
        var tries = 0, failures: [String] = []
        while tries < 6, record.secondsLeft > Leaves.lastReadingSeconds {
            tries += 1
            record.action("tap \(control)") { app.buttons[control].tap() }
            let before = leafShown(in: app)
            app.typeKey("l", modifierFlags: [])
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            var found: Int?
            for step in 1...12 where found == nil {
                found = Leaves.leaf(in: record.speech("back \(step)") { try service.moveBackward() })
            }
            let shown = leafShown(in: app)
            record.note("try \(tries): page \(before ?? 0) turned to \(shown ?? 0), VoiceOver found \(found ?? 0)")
            if found == nil || found != shown || shown == before { failures.append("page \(shown ?? 0): found \(found ?? 0)") }
        }
        XCTAssertEqual(failures, [], "VoiceOver passed over a page that had come in")
        XCTAssertGreaterThanOrEqual(tries, 4, "Too few tries")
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
}

/// Where VoiceOver is after a skip from inside the formatted text, one page at a time (FR95): on the paragraph the skip came to,
/// which it says once, or where it was if that is the paragraph. A class of its own, so that a run's part takes half the time.
final class FormattedTextSkipsVoiceOverUITests: TextMouthUITestCase {
    /// The skips from inside the text, the book paused. Two of the three come back to the first paragraph of a page from its
    /// second, on every page after the first: there the app once took VoiceOver to be where it wasn't, and left it.
    func testVoiceOverGoesAlongWithSkipsPaused() throws {
        try tryTheMoves([.quick, .back, .backAgain], playing: false)
    }

    /// The skips from inside the text, the book playing.
    func testVoiceOverGoesAlongWithSkipsPlaying() throws {
        try tryTheMoves([.quick, .back, .forward], playing: true)
    }

    /// A skip to the next sentence of the paragraph VoiceOver is on, the book paused: VoiceOver stays, and says that sentence
    /// alone, whether or not the app knew it to be there. From another paragraph it is taken back.
    func testVoiceOverStaysWithASkipInsideItsParagraphPaused() throws {
        try tryTheMoves([.inside, .insideFromElsewhere, .insideAfterReturn], playing: false, text: Leaves.sentencesText)
    }

    /// The same, the book playing: where VoiceOver stays, it says nothing, since the speech does.
    func testVoiceOverStaysWithASkipInsideItsParagraphPlaying() throws {
        try tryTheMoves([.inside, .insideFromElsewhere, .insideAfterReturn], playing: true, text: Leaves.sentencesText)
    }

    /// With Play from VoiceOver's place on, each swipe onto a paragraph tells the app which one VoiceOver is on, so that the
    /// two-finger double tap plays from that one; nothing here can make that gesture. VoiceOver says what it says without the
    /// setting, each paragraph's own words.
    func testASwipeTellsItsParagraphWithPlayFromVoiceOversPlaceOn() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let launch = try launchTheMoves(text: Leaves.pairsText, playing: false, arguments: ["-playsFromVoiceOverPlace", "<true/>"])
        let (app, service, record) = (launch.app, launch.service, launch.record)
        comeToTheFirstParagraph(in: launch)
        var swipes = 0, failures: [String] = []
        while record.secondsLeft > Leaves.lastReadingSeconds {
            // On each page from its first paragraph to its second, to Next page, and the same way back.
            for forward in [true, true, false, false] {
                _ = try focusLines(of: launch)
                let words = forward
                    ? record.speech("moveForward") { try service.moveForward() }
                    : record.speech("moveBackward") { try service.moveBackward() }
                RunLoop.current.run(until: Date().addingTimeInterval(0.7))
                // By name, since both can come in one millisecond, the finest the log tells.
                let lines = try focusLines(of: launch).map(\.text).filter { $0.contains("=") }.sorted()
                let block = Leaves.leaf(in: words).flatMap { leaf in leafShown(in: app).map { leaf - $0 } } ?? -1
                let wanted = ["FORMATTED_FOCUS block=\(block)", "FORMATTED_FOCUS moved=to the page's focus"]
                swipes += 1
                record.note("swipe \(swipes) to \"\(words ?? "")\": \(lines)")
                if lines != wanted { failures.append("\(words ?? "nothing"): \(lines), not \(wanted)") }
            }
            _ = try turnThePage(forward: true, in: launch)
            RunLoop.current.run(until: Date().addingTimeInterval(1.5))
        }
        record.note("\(swipes) swipes, wrong: \(failures.count)")
        XCTAssertEqual(failures, [], "A swipe didn't tell the app where VoiceOver is")
        XCTAssertGreaterThanOrEqual(swipes, 20, "Too few swipes: three launches need sixty")
    }
}

// MARK: - What Both Classes Need

/// The books of these tests, whose paragraphs are numbered leaves, and how long a launch tries.
@MainActor
private enum Leaves {
    /// How many pages the book has: more than a test turns.
    static let pageCount = 90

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

    /// The moves' book: two paragraphs a page, so that a page's first paragraph is not its last, and each a sentence that
    /// takes the app's voice several seconds, so that speech is still in it as VoiceOver lands.
    static let pairsText = pairs { "Leaf \($0) tells how the ferry went out at noon with the post and came home again at four with wet nets." }

    /// The same with two sentences a paragraph, as books have them, so that a skip can stay inside one.
    static let sentencesText = pairs {
        "Leaf \($0) tells how the ferry went out at noon with the post and came home again at four with wet nets. "
            + "\(secondSentence) of leaf \($0), and tells how the crew sat down to soup and bread before they mended the nets again."
    }

    /// How the second sentence of a paragraph of `sentencesText` begins.
    static let secondSentence = "This is the other sentence"

    /// A book of `pageCount` pages with two paragraphs each, the words of paragraph number n by `words`.
    private static func pairs(_ words: (Int) -> String) -> String {
        (1...pageCount).map { "\(words(2 * $0 - 1))\n\n\(words(2 * $0))" }.joined(separator: "\n\n\u{0C}") + "\n"
    }
}

/// The commands that bring VoiceOver along. `backAgain` lands on one paragraph and then, with VoiceOver left alone, on the
/// one before it. While the book plays, a skip back is two presses, since the first one goes only to the start of the
/// sentence that plays. `inside` goes to a paragraph's second sentence, once VoiceOver has landed on that paragraph,
/// `insideFromElsewhere` does so after a swipe has taken VoiceOver to the next one, and `insideAfterReturn` after another
/// swipe has brought it back, which the app can't know.
private enum Move: String, CaseIterable {
    case forward = "skip forward", back = "skip back", backAgain = "skip forward and back", quick = "three quick skips"
    case inside = "skip inside the paragraph", insideFromElsewhere = "skip inside the paragraph left by a swipe"
    case insideAfterReturn = "skip inside the paragraph returned to by a swipe"
    case goToPage = "Go to Page", nextPage = "Next page", previousPage = "Previous page"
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

/// What came of a move: where the app sent VoiceOver, what VoiceOver said, and where it stands.
@available(iOS 27.0, *)
@MainActor
private struct Outcome {
    /// The paragraph the app meant, by its own log: the page's first one shown, and the block it named after it.
    let aimed: Int?
    /// Whether VoiceOver was there already, by the app's own log: known before it asked, or found out by asking.
    let stayed: Bool
    /// Whether the app sent VoiceOver to a page that had just come in, and was told of no landing there.
    let untold: Bool
    /// How many times the app asked VoiceOver to go somewhere, and how many times VoiceOver landed in the text after it, or
    /// at all where the app asked for nothing.
    let asks: Int, landings: Int
    /// VoiceOver's new words after that, and the paragraphs whose beginning they are.
    let words: [String], said: [Int]
    /// The paragraph VoiceOver stands on, read by two moves of it.
    var now: Int?

    init(of phrases: [VoiceOverPhrase], after standing: String?, _ lines: [(at: TimeInterval, text: String)], shown: Int?) {
        /// The number at the end of a line that begins with `name`.
        func block(_ name: String, in line: String) -> Int? {
            line.hasPrefix("FORMATTED_FOCUS \(name)=") ? line.split(separator: "=").last.flatMap { Int($0) } : nil
        }
        let asked = lines.filter { block("asked", in: $0.text) != nil }
        /// The block of a line that says where the app meant VoiceOver to be.
        func aim(in line: String) -> Int? { ["asked", "stays", "untold"].lazy.compactMap { block($0, in: line) }.first }
        let last = lines.last { aim(in: $0.text) != nil }?.text ?? ""
        (asks, stayed, untold) = (asked.count, block("stays", in: last) != nil, block("untold", in: last) != nil)
        aimed = aim(in: last).flatMap { block in shown.map { $0 + block } }
        let since = asked.last?.at ?? 0
        landings = lines.filter { $0.at >= since && $0.text.hasPrefix("FORMATTED_FOCUS moved=") }.count
        // The service gives VoiceOver's last words again until it has new ones.
        words = phrases.drop { $0.words == standing }.filter { $0.heard.timeIntervalSince1970 >= since }.map(\.words)
        said = words.compactMap { Leaves.leaf(in: $0) }
    }
}

/// How a move was made: when its last press began, the longest time between two presses of a key, in seconds, VoiceOver's
/// last words before the last press, and how many more keys reached the app than were pressed.
private struct Press {
    var at = Date(), apart: TimeInterval = 0
    var standing: String?
    var extraKeys = 0
}

private extension TextMouthUITestCase {
    /// The first paragraph the formatted text shows; nil while none is there. Read by one snapshot, since the page
    /// may turn at any moment and asking a paragraph that has just gone for its label fails the test.
    func leafShown(in app: XCUIApplication) -> Int? {
        let words = app.webViews.firstMatch.staticTexts.matching(Leaves.isLeaf).firstMatch
        return Leaves.leaf(in: Self.snapshot(of: words)?.label)
    }

    /// VoiceOver's words where it is now, read by a move back and a move forward again, as nothing tells them without a
    /// move once VoiceOver has said something else.
    @available(iOS 27.0, *)
    func place(of service: XCUIVoiceOverService, record: VoiceOverProbeRecord) -> String? {
        record.speech("moveBackward to read VoiceOver's place") { try service.moveBackward() }
        return record.speech("moveForward to read VoiceOver's place") { try service.moveForward() }
    }

    /// Whether `outcome` is what a listener needs after `move`, `standing` being VoiceOver's words as it was pressed.
    @available(iOS 27.0, *)
    func isRight(_ outcome: Outcome, after move: Move, playing: Bool, within right: ClosedRange<Int>, standing: String?) -> Bool {
        guard let aimed = outcome.aimed, right.contains(aimed), outcome.now == aimed else { return false }
        let sentences = outcome.words.filter { $0.hasPrefix(Leaves.secondSentence) }.count
        let isInside = move == .inside || move == .insideAfterReturn
        if outcome.stayed {
            // It was there already only if its words before the command were that paragraph's. Then it lands nowhere and doesn't
            // say the paragraph again. While the book plays the app asks it all the same (B286). Paused it asks only if it was
            // told of a swipe, which it isn't always, and says the new sentence.
            let asks = playing ? 1...1 : 0...(move == .insideAfterReturn ? 1 : 0)
            return Leaves.leaf(in: standing) == aimed && outcome.said.isEmpty && outcome.landings == 0
                && (asks.contains(outcome.asks) || !isInside)
                && sentences == (isInside && !playing ? 1 : 0)
        }
        // From anywhere else it comes to the paragraph and says that one, once. Paused, a skip inside VoiceOver's own paragraph
        // moves it nowhere; while the book plays, the speech may have gone on to the next one. It lands once, which the app
        // isn't always told on a new page. A sheet that closes, and a button pressed that goes with its page, may put it
        // somewhere else first.
        return outcome.asks == 1 && sentences == 0 && (playing || !isInside) && outcome.said == [aimed]
            && (outcome.landings == (outcome.untold ? 0 : 1) || [.goToPage, .nextPage, .previousPage].contains(move))
    }

    /// Opens a book of `text` one page at a time, playing or not, with VoiceOver on and the app's keys and log noted.
    @available(iOS 27.0, *)
    func launchTheMoves(text: String, playing: Bool, arguments: [String] = []) throws -> Launch {
        let (service, record) = try voiceOver(place: "formatted-moves")
        let book = try writeFileToSend(named: "VoiceOver Moves Sample.txt", data: Data(text.utf8))
        let keys = try noteFolder(), log = try noteFolder()
        let app = try launchIntoTheReader(sendingBookAt: book, arguments: arguments, environment: [
            "TEXTMOUTH_UI_KEYS": keys.path, "TEXTMOUTH_UI_LOG": log.path, "TEXTMOUTH_TRACE_LOG": "1",
        ])
        try showFormattedText(byPage: true, in: app)
        if playing { try pressPlay(in: app) }
        try turnOn(service, record: record)
        return Launch(app: app, service: service, record: record, keys: keys, log: log)
    }

    /// Brings VoiceOver to the first paragraph, where the speech begins, and gives its words there. It goes one paragraph too
    /// far and back, since its words begin with the text's name as it comes in.
    @available(iOS 27.0, *)
    @discardableResult
    func comeToTheFirstParagraph(in launch: Launch) -> String? {
        XCTAssertNotNil(launch.record.moveForward(launch.service, untilWordsBegin: "Leaf ", limit: 12), "VoiceOver never came into the text")
        return launch.record.moveBackward(launch.service, untilWordsBegin: "Leaf ", limit: 1)
    }

    /// Goes through `moves`, one after another and again, for as long as the launch has time. After each, VoiceOver must be
    /// on the first paragraph of the page asked for or on the paragraph the skip came to, must have said that one, and no
    /// other paragraph on its way, and must have landed in the text once. Where it was there already it must stay.
    ///
    /// A try takes 6 to 10 seconds on GitHub's Mac and a launch has about 140 for them, so no test has more than three moves.
    /// VoiceOver speaks at its usual rate: the simulator's takes no key for a faster one.
    func tryTheMoves(_ moves: [Move], playing: Bool, text: String = Leaves.pairsText) throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let state = playing ? "playing" : "paused"
        let launch = try launchTheMoves(text: text, playing: playing)
        let (app, service, record) = (launch.app, launch.service, launch.record)
        /// VoiceOver's words where it is, the paragraph they name, and the paragraph the latest skip or Go to Page came to.
        var words = comeToTheFirstParagraph(in: launch), on = Leaves.leaf(in: words), spoken = 1
        _ = try focusLines(of: launch)
        var tries: [Move: Int] = [:], stays = 0, untold = 0, leftOut = 0, failures: [String] = []
        /// Whether the speech is in the first sentence of its paragraph, as it is in the book's when the test begins.
        var isInFirstSentence = true
        /// Writes the counts, by which three launches are added up.
        func noteTheCounts() {
            let counts = Move.allCases.filter(moves.contains).map { "\($0.rawValue) \(tries[$0] ?? 0)" }.joined(separator: ", ")
            record.note(
                "\(state): tries: \(counts); VoiceOver there already: \(stays); landings untold: \(untold); "
                    + "left out, a key came twice: \(leftOut); wrong: \(failures.count)"
            )
        }
        trying: while record.secondsLeft > Leaves.lastReadingSeconds {
            for move in moves where record.secondsLeft > Leaves.lastReadingSeconds {
                if on == nil {
                    // A try that lost VoiceOver costs the next one nothing: the commands take it along only from inside the text.
                    record.note("VoiceOver is brought back into the text")
                    words = record.moveBackward(service, untilWordsBegin: "Leaf ", limit: 6)
                        ?? record.moveForward(service, untilWordsBegin: "Leaf ", limit: 12)
                    on = Leaves.leaf(in: words)
                }
                let page = leafShown(in: app).map { ($0 + 1) / 2 } ?? 1
                // Far from the last page, and another page each time.
                let asked = page > Leaves.pageCount / 2 ? 3 + (tries[.goToPage] ?? 0) : page + 5
                let press: Press
                do {
                    press = try make(move, askingFor: asked, fromFirstSentence: isInFirstSentence, playing: playing, in: launch)
                } catch where !failures.isEmpty {
                    // What was wrong before is why this move can't be made: a page left behind has no Previous page, say.
                    record.note("stopped, \(move.rawValue) can't be made: \(error)")
                    break trying
                }
                let phrases = self.phrases(service, record: record, for: 2.5, every: 0.1)
                // A key's second coming can take a second. Go to Page's keys are typed into its field, and aren't counted.
                let extraKeys = try move == .goToPage ? 0 : press.extraKeys + newNotes(in: launch.keys, since: &launch.readKeys).count
                // Read before VoiceOver is moved to find its place, which lands it again.
                let lines = try focusLines(of: launch).filter { $0.at >= press.at.timeIntervalSince1970 }
                if move == .goToPage, app.textFields["Page"].exists {
                    throw VoiceOverTestStopped(what: "Go to Page stayed open after \(asked)", lines: record.lines)
                }
                let shown = leafShown(in: app)
                var outcome = Outcome(of: phrases, after: press.standing, lines, shown: shown)
                words = place(of: service, record: record)
                outcome.now = Leaves.leaf(in: words)
                isInFirstSentence = false
                if extraKeys > 0 {
                    // One more skip than the test made, or none if it came too soon to skip: the next try begins from where the
                    // speech is now. Paused inside a paragraph that is a sentence more, the first one of the paragraph after.
                    leftOut += 1
                    record.note("left out, \(move.rawValue): a key came twice; on \(outcome.now ?? 0), sent to \(outcome.aimed ?? 0)")
                    isInFirstSentence = !playing && outcome.aimed == spoken + 2
                    (on, spoken) = (outcome.now, outcome.aimed ?? spoken)
                    continue
                }
                /// The paragraphs the command may have led to: one, unless the speech has gone on by itself since the last one.
                let right: ClosedRange<Int>
                switch move {
                case .nextPage: right = 2 * page + 1...2 * page + 1
                case .previousPage: right = 2 * page - 3...2 * page - 3
                case .goToPage: right = 2 * asked - 1...2 * asked - 1
                case .back where playing: right = max(1, spoken - 2)...spoken + 6
                case .forward, .inside, .insideFromElsewhere, .insideAfterReturn, .quick, .back, .backAgain:
                    let there = max(1, spoken + ([.quick: 3, .back: -1, .backAgain: 0][move] ?? 1))
                    right = there...there + (playing ? 6 : 0)
                }
                let isRight = isRight(outcome, after: move, playing: playing, within: right, standing: press.standing)
                tries[move, default: 0] += 1
                if outcome.stayed { stays += 1 }
                if outcome.untold { untold += 1 }
                let way = outcome.stayed ? ", there already" : outcome.untold ? ", landing untold" : ""
                let summary = "on \(outcome.now.map(String.init) ?? "nothing"), "
                    + "sent to \(outcome.aimed.map(String.init) ?? "nothing")\(way), right is \(right), "
                    + "said \(outcome.said), landed \(outcome.landings) times"
                record.note(
                    "try \(state) \(move.rawValue): \(isRight ? "right" : "WRONG"), from \(on ?? 0), \(summary), "
                        + "page begins with \(shown ?? 0), presses \(VoiceOverProbeRecord.seconds(press.apart)) s apart"
                )
                // Everything in the order it happened, from the command's last press on.
                record.note("  stood on \"\(press.standing ?? "")\"")
                let heard = phrases.map { (at: $0.heard.timeIntervalSince1970, text: "said \"\($0.words)\", the last words in \($0.answers) answers") }
                for line in (heard + lines.map { (at: $0.at, text: "app \($0.text)") }).sorted(by: { $0.at < $1.at }) {
                    record.note("  +\(VoiceOverProbeRecord.seconds(line.at - press.at.timeIntervalSince1970)) s: \(line.text)")
                }
                record.note("  stands on \"\(words ?? "")\"")
                if !isRight { failures.append("\(state), \(move.rawValue): \(summary)") }
                guard app.webViews.firstMatch.exists else {
                    noteTheCounts()
                    throw VoiceOverTestStopped(what: "\(move.rawValue) left the reader for \(screen(of: app))", lines: record.lines)
                }
                on = outcome.now
                // Where the speech is, whether or not VoiceOver went along.
                if move != .nextPage, move != .previousPage { spoken = playing ? outcome.aimed ?? spoken : right.lowerBound }
            }
        }
        noteTheCounts()
        XCTAssertEqual(failures, [], "VoiceOver did not go along")
        XCTAssertGreaterThanOrEqual(moves.map { tries[$0] ?? 0 }.min() ?? 0, 3, "Too few tries: three launches need eight of each")
        if moves.contains(.inside) { XCTAssertGreaterThanOrEqual(stays, 3, "Too few skips stayed inside a paragraph") }
    }

    /// The title of the screen in front, for a test that finds itself out of the reader.
    func screen(of app: XCUIApplication) -> String {
        Self.snapshot(of: app.navigationBars.firstMatch)?.identifier ?? "a screen without a title"
    }

    /// What the app has logged of VoiceOver's focus since the last asking, oldest first, each line with its seconds since 1970:
    /// `FORMATTED_FOCUS asked=2` as the app sends VoiceOver to a paragraph, `stays=2` where it was there already, `untold=2`
    /// where no landing was told on a new page, `block=2` for the page's own focus, `moved` for a landing of VoiceOver's in the
    /// text, `early` for one while a page loads, `outside` for one beside the text, `unplaced` for one the app can't place, and
    /// `VOICEOVER_NOT_FOLLOWED` for a request VoiceOver didn't follow.
    @available(iOS 27.0, *)
    func focusLines(of launch: Launch) throws -> [(at: TimeInterval, text: String)] {
        try newNotes(in: launch.log, since: &launch.readLog)
            .compactMap { line in
                let parts = line.split(separator: " ", maxSplits: 1)
                guard parts.count == 2, let at = TimeInterval(parts[0]) else { return nil }
                let start = parts[1].range(of: "FORMATTED_FOCUS") ?? parts[1].range(of: "VOICEOVER_NOT_FOLLOWED")
                return start.map { (at: at, text: String(parts[1][$0.lowerBound...])) }
            }
            .sorted { $0.at < $1.at }
    }

    /// Makes `move` as a VoiceOver user does: a skip and Go to Page by their keys, a page by its button in the text.
    /// `fromFirstSentence` says that the speech is in the first sentence of its paragraph.
    @available(iOS 27.0, *)
    func make(_ move: Move, askingFor page: Int, fromFirstSentence: Bool, playing: Bool, in launch: Launch) throws -> Press {
        let (app, service) = (launch.app, launch.service)
        /// How many more keys reached the app than were pressed, in all of the move.
        var extraKeys = 0
        _ = try newNotes(in: launch.keys, since: &launch.readKeys)
        /// VoiceOver's last words.
        func standing() -> String? { try? service.currentSpeech().utterance }
        /// Presses `key` `count` times, each by `press` and `pause` seconds apart at least, writes what reached the app, and stops
        /// the test when that was another key: nothing after it would mean anything. With VoiceOver on, GitHub's Mac hands
        /// about one press in a hundred to the app twice (Q75), and the try is left out.
        func skip(_ key: String, _ count: Int, pause: TimeInterval = 0, press: () throws -> Void) throws -> Press {
            var made = Press()
            for number in 1...count {
                if number > 1 { RunLoop.current.run(until: Date().addingTimeInterval(pause)) }
                let words = standing(), now = Date()
                if number > 1 { made.apart = max(made.apart, now.timeIntervalSince(made.at)) }
                (made.at, made.standing) = (now, words)
                try press()
            }
            // The app notes a key once it has taken it. One more of the move's skip before is among them if it came late.
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            let met = try newNotes(in: launch.keys, since: &launch.readKeys)
            launch.record.note("\(key), pressed \(count) times, reached the app \(met.count) times, as \(met)")
            extraKeys += met.count - count
            // Two more in one move could leave the speech in either sentence.
            guard met.count >= count, extraKeys <= 1 || move == .quick, met.allSatisfy({ $0.hasPrefix("\(key): ") }) else {
                throw VoiceOverTestStopped(
                    what: "\(key), pressed \(count) times, reached the app as \(met), and it is now at \(screen(of: app))",
                    lines: launch.record.lines
                )
            }
            made.extraKeys = extraKeys
            return made
        }
        /// Presses a skip's key, which `typeKey` follows by half a second's wait for the app, as long as the app waits for a next one.
        func skip(_ key: String, _ count: Int = 1, pause: TimeInterval = 0) throws -> Press {
            try skip(key, count, pause: pause) { app.typeKey(key.lowercased(), modifierFlags: []) }
        }
        /// The time VoiceOver takes to land on a paragraph and begin with it.
        let landing: TimeInterval = 1.5
        switch move {
        case .forward: return try skip("L")
        case .back: return try skip("J", playing ? 2 : 1, pause: 0.45)
        case .backAgain:
            _ = try skip("L")
            RunLoop.current.run(until: Date().addingTimeInterval(landing))
            return try skip("J")
        case .inside, .insideFromElsewhere, .insideAfterReturn:
            // To the next paragraph's first sentence, from this one's second.
            _ = try skip("L", fromFirstSentence ? 2 : 1)
            RunLoop.current.run(until: Date().addingTimeInterval(landing))
            if move != .inside { launch.record.speech("moveForward off the paragraph") { try service.moveForward() } }
            if move == .insideAfterReturn { launch.record.speech("moveBackward onto it again") { try service.moveBackward() } }
            return try skip("L")
        case .quick: return try skip("L", 3) { try pressHardwareKey(.keyboardL, called: "L") }
        case .goToPage:
            let field = try openGoToPage(in: launch)
            // The page it proposes goes first. Not by Command-A: the simulator can lose a key as its own keyboard goes away.
            let number = String(repeating: XCUIKeyboardKey.delete.rawValue, count: 4) + "\(page)"
            try type(number, into: field, named: "Page field", in: app)
            let press = Press(standing: standing())
            try type("\n", into: field, named: "Page field", in: app)
            return press
        case .nextPage, .previousPage:
            let words = standing()
            return Press(at: try turnThePage(forward: move == .nextPage, in: launch), standing: words)
        }
    }

    /// Opens Go to Page by its key, and gives its field.
    ///
    /// The first key with modifiers that a launch typed while the book played under VoiceOver reached UIKit without its Command,
    /// in three launches of three, and each of the 23 other presses came whole, 11 of them in the same state. That is the
    /// typing's fault and not the app's, so such a key is pressed again, once.
    @available(iOS 27.0, *)
    func openGoToPage(in launch: Launch) throws -> XCUIElement {
        let field = launch.app.textFields["Page"]
        var met: [String] = []
        for patience in [6.0, 15.0] {
            _ = try newNotes(in: launch.keys, since: &launch.readKeys)
            launch.app.typeKey("g", modifierFlags: [.command, .option])
            if field.appears(within: patience) { return field }
            met = try newNotes(in: launch.keys, since: &launch.readKeys)
            guard met.count == 1, met[0].hasPrefix("Option + G: ") else { break }
            launch.record.note("Go to Page's key reached the app without its Command")
        }
        throw VoiceOverTestStopped(what: "Go to Page opened no field; its key reached the app as \(met)", lines: launch.record.lines)
    }

    /// Goes to the page's Next page or Previous page as a listener does, by swipes from the paragraph VoiceOver is on, and
    /// presses it with a double tap. Returns when the double tap began.
    ///
    /// Not by a tap on the button: VoiceOver's landing scrolls the page, and XCTest took a button's place from before the
    /// scrolling once in fourteen presses, 38 points off. The tap then landed on nothing, and the double tap pressed a button
    /// VoiceOver wasn't on.
    @available(iOS 27.0, *)
    func turnThePage(forward: Bool, in launch: Launch) throws -> Date {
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
