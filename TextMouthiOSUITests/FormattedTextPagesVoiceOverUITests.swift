import XCTest

/// Where VoiceOver is before and after the iPhone's formatted text shows another page of the book (FR95), driven as
/// `FormattedTextVoiceOverUITests` drives it and by the same rule: **the tests turn VoiceOver on**, so each skips unless a run
/// sent by hand asked for it on a GitHub runner, and the end of each turns it off.
///
/// TextMouth asks VoiceOver for nothing when a page turns, so what a test hears is what VoiceOver does by itself. Every turn
/// is one try, written as a `VOPROBE formatted-page-turn` or `VOPROBE formatted-next-page` line, with VoiceOver's place
/// before it and after it. Sixty tries without a failure rule out what happens once in twenty times
/// (`docs/developer/testing-voiceover.md`, "A run that settles its question"): by estimate two launches of the first test
/// and three of the second, over which the summary lines' counts are added up.
final class FormattedTextPagesVoiceOverUITests: TextMouthUITestCase {
    /// How many pages the book has: more than a test turns.
    static let pageCount = 90

    /// The book: a paragraph a page, which takes the usual voice two or three seconds. A form feed begins each page after the
    /// first.
    static let text = (1...pageCount).map { "Leaf \($0) is one short page of this book." }.joined(separator: "\n\n\u{0C}") + "\n"

    /// How long each test turns pages, in seconds: the rest of the probe's budget is for the launch and the last reading.
    static let turningSeconds: TimeInterval = 150

    /// The page whose words `words` hold, or nil.
    static func leaf(in words: String?) -> Int? {
        guard let words, let start = words.range(of: "Leaf ") else { return nil }
        return Int(words[start.upperBound...].prefix { $0.isNumber })
    }

    /// The page the formatted text shows, by its first words; nil while none is there.
    private func leafShown(in app: XCUIApplication) -> Int? {
        let words = app.webViews.firstMatch.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Leaf ")).firstMatch
        return words.exists ? Self.leaf(in: words.label) : nil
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
        let end = Date().addingTimeInterval(Self.turningSeconds)
        while Date() < end {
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
        XCTAssertGreaterThanOrEqual(turns, 10, "Too few pages turned to tell anything")
        XCTAssertEqual(saidAtATurn, [], "VoiceOver spoke by itself as pages turned")
        XCTAssertEqual(after, before, "VoiceOver left its button as pages turned")
    }

    /// The page turned with its own Next page button, pressed as a VoiceOver user presses it, with the book paused: where
    /// VoiceOver goes by itself, since the button it was on is gone with the old page. The test asserts only that the pages
    /// turned: the place VoiceOver should come to is the user's to say, and these lines are what they decide by.
    func testWhereVoiceOverGoesAfterNextPage() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "formatted-next-page")
        let app = try openTheBook()
        try turnOn(service, record: record)

        var places: [String: Int] = [:]
        var page = 1
        let end = Date().addingTimeInterval(Self.turningSeconds)
        while Date() < end {
            try pressUnderVoiceOver(
                app.webViews.firstMatch.buttons["Next page"], called: "Next page",
                until: { self.leafShown(in: app) == page + 1 }, service: service, record: record
            )
            page += 1
            let said = listen(service, record: record, after: "Next page", for: 1.5, every: 0.5).last ?? "nothing"
            let here = place(of: service, record: record)
            let kind = Self.leaf(in: here).map { $0 == page ? "the new page's words" : "another page's words" } ?? here ?? "nothing"
            // A page break's words hold the page's number, and are one kind.
            places[kind.hasPrefix("Page \(page)") ? "the new page's number" : kind, default: 0] += 1
            record.note("try \(page - 1): before, on Next page of page \(page - 1); after, said \(said), on \(here ?? "nothing")")
        }
        let summary = places.sorted { $0.value > $1.value }.map { "\($0.value) times on \($0.key)" }.joined(separator: "; ")
        record.note("after \(page - 1) presses of Next page VoiceOver was \(summary)")
        XCTAssertGreaterThan(page, 10, "Too few pages turned to tell anything")
    }
}
