import XCTest

/// Search Library on the iPhone (DR01), as XCUITest reads it in the
/// simulator: where its button is, what its screen reads and in what order,
/// what a search lists, what a result does, and Apple's accessibility audit.
///
/// The searches are typed into the field, as a person types them. The
/// keyboard clicks aloud, so a test that types runs only where sound is
/// allowed, on a GitHub runner (`TextMouthUITestCase.requireSound`). Nothing
/// is played: a result's jump is silent, since Auto-play after navigation is
/// off in the sandbox the launch gets.
final class LibrarySearchUITests: TextMouthUITestCase {
    /// The word every search here is for, as `SearchUITests` has it: in
    /// Alice's Adventures in Wonderland it names one character, in several
    /// chapters, always with its capital.
    static let word = "Cheshire"

    /// The screen's title, and the label of the button that opens it.
    static let title = "Search Library"
    /// The search field's label.
    static let fieldLabel = "Search the library"
    /// The status line before anything is typed.
    static let idleStatus = "Type text to find in every book of the library."

    // MARK: - Getting there

    /// Presses Search Library on the Library screen showing, and waits for
    /// its screen.
    private func openSearchLibrary(in app: XCUIApplication) {
        let button = app.buttons[Self.title]
        XCTAssertTrue(button.appears(within: Self.patience), "No Search Library button:\n\(app.debugDescription)")
        tap(button, until: app.navigationBars[Self.title], in: app, what: "the Search Library button")
    }

    /// Launches with Alice, which the app imports and opens, goes Back to
    /// the Library, opens Search Library, and types `text` into its field.
    /// Keep motion for the jump to a result and for dismissing the keyboard before the audit.
    private func searchTheLibrary(for text: String, environment: [String: String] = [:]) throws -> XCUIApplication {
        try requireSound("Typing a search")
        let app = try launchIntoTheReader(environment: environment)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Library"].appears(within: Self.patience), "Back didn't reach the Library:\n\(app.debugDescription)")
        openSearchLibrary(in: app)
        try type(text, intoFieldLabeled: Self.fieldLabel, in: app)
        return app
    }

    /// Waits, for at most `patience`, for a status line holding `words`, as a
    /// finished search's does, and returns the screen's elements in order,
    /// from its title on.
    private func waitForStatus(holding words: String, in app: XCUIApplication) throws -> [Element] {
        let status = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: Self.patience), "No status holding \"\(words)\":\n\(app.debugDescription)")
        return try elementsOfSheet(titled: Self.title, in: app)
    }

    // MARK: - What it reads

    /// Search Library is on the Library screen right after its title, before
    /// the rest; its screen reads its title, the field, the status line that
    /// asks for text, then Match Case and Regular Expression, each a switch
    /// that is off, with no progress, Stop, or result before a search.
    func testTheLibraryOpensSearchLibraryWhichReadsItsControlsInOrder() throws {
        let app = try launch(sendingBookAt: nil, environment: Self.withoutAnimations)
        XCTAssertTrue(app.navigationBars["Library"].waitForExistence(timeout: Self.patience), "No Library:\n\(app.debugDescription)")
        assertOrder(["Library", Self.title, "Settings", "Add to Library"], in: try elementsInOrder(of: app))
        assertLast("Add to Library", in: try elementsInOrder(of: app))

        openSearchLibrary(in: app)
        XCTAssertTrue(app.textFields[Self.fieldLabel].waitForExistence(timeout: Self.patience), "No field:\n\(app.debugDescription)")
        let elements = try elementsOfSheet(titled: Self.title, in: app)

        assertOrder([Self.title, Self.fieldLabel, Self.idleStatus, "Match Case", "Regular Expression"], in: elements)
        for label in ["Match Case", "Regular Expression"] {
            let control = try XCTUnwrap(elements.first { $0.label == label }, "No \(label)")
            XCTAssertEqual(control.type, .switch, "\(label) isn't a switch")
            XCTAssertEqual(control.value, "0", "\(label) isn't off as the screen opens")
        }
        for label in ["Stop", "Search progress"] {
            XCTAssertFalse(elements.contains { $0.label == label }, "\(label) shows with no search running: \(Self.describe(elements))")
        }
        keepScreenshot(of: app, named: "Search Library, nothing typed")

        // Back returns to the Library.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Library"].appears(within: Self.patience), "Back didn't reach the Library")
    }

    // MARK: - A search, and what a result does

    /// The key must pass the same folder to Search in as the bar button.
    func testSearchLibraryKeyTakesTheVisibleFolder() throws {
        try requireSound("Typing a folder name")
        let app = try launch(sendingTheBook: false)
        pressFirstCommandKey(in: app)
        let folder = app.buttons["Folder settings for Lectures"]
        tap(try makeFolder(named: "Lectures", in: app), until: folder, in: app, what: "Lectures")
        app.typeKey("f", modifierFlags: [.command, .option])
        let bar = app.navigationBars[Self.title]
        XCTAssertTrue(bar.appears(within: Self.patience), "The folder missed Option-Command-F")
        let choices = app.navigationBars["Search in"]
        tap(app.buttons["Search in"], until: choices, in: app, what: "Search in")
        XCTAssertTrue(app.buttons["Folder Lectures and its subfolders"].appears(within: Self.patience))
        closeSheet(titled: "Search in", with: "Cancel", in: app)
        tap(bar.buttons.element(boundBy: 0), until: folder, in: app, what: "Back to Lectures")
    }

    /// The menu can be left without choosing a result. The same command
    /// from a result reuses the existing search, with one Back to Library.
    func testBookActionsAndTheReaderKeyReachTheSameSearch() throws {
        try requireSound("Typing a search from the reader")
        let notes = try noteFolder()
        let app = try launchIntoTheReader(environment: ["TEXTMOUTH_UI_KEYS": notes.path])
        pressFirstCommandKey(in: app)
        let bar = app.navigationBars[Self.title]
        let back = app.navigationBars.buttons.element(boundBy: 0)
        let actions = app.buttons["Book Actions"]
        let search = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Search Library…")).firstMatch
        tap(actions, until: search, in: app, what: "Book Actions")
        tap(search, until: bar, in: app, what: "Search Library in Book Actions")
        back.tap()
        // Check the old search has gone before counting its bar as a response to the key.
        // Book Actions can be in the tree while the reader is still behind that search.
        guard bar.disappears(within: Self.patience), actions.becomesHittable(within: Self.patience) else {
            return XCTFail("Back did not return to a usable reader")
        }

        // Send the key just once. On a miss, report which keys reached the window and
        // which screens could take them, including the first Command key for comparison.
        app.typeKey("f", modifierFlags: [.command, .option])
        guard bar.appears(within: Self.patience) else {
            var read = Set<URL>()
            let keys = try newNotes(in: notes, since: &read)
            return XCTFail("The reader missed Option-Command-F. The window recorded \(keys)")
        }
        try type(Self.word, intoFieldLabeled: Self.fieldLabel, in: app)
        _ = try waitForStatus(holding: " in 1 book", in: app)
        let row = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", ", in \(Self.bookTitle)")).firstMatch
        tap(row, until: actions, in: app, what: "the search result")
        tap(actions, until: search, in: app, what: "Book Actions at a match")
        tap(search, until: bar, in: app, what: "the earlier search")
        XCTAssertTrue(row.appears(within: Self.patience), "The search lost the result")
        back.tap()
        XCTAssertTrue(app.navigationBars["Library"].appears(within: Self.patience), "A second reader or search is still on the stack")
    }

    /// A word of the one book in the library is found: the status counts its
    /// matches in 1 book, the book's heading names it with its author and
    /// count, and each result is a button that reads the match, where it is,
    /// and the book. Choosing one opens the book's reader at the match, and
    /// Back returns to Search Library with its results.
    func testASearchListsTheBooksMatchesAndAResultOpensTheBookThere() throws {
        let app = try searchTheLibrary(for: Self.word)
        let elements = try waitForStatus(holding: " in 1 book", in: app)

        let headingStart = "\(Self.bookTitle), by \(Self.bookAuthor): "
        let heading = try XCTUnwrap(
            elements.firstIndex { $0.label.hasPrefix(headingStart) },
            "No heading for the book in: \(Self.describe(elements))"
        )
        XCTAssertTrue(elements[heading].label.hasSuffix(" matches"), "The heading doesn't count the matches: \(elements[heading].label)")
        let first = try XCTUnwrap(
            elements[elements.index(after: heading)...].first { $0.type == .button },
            "No result after the heading in: \(Self.describe(elements))"
        )
        XCTAssertTrue(first.label.contains(Self.word), "The first result doesn't hold the word: \(first.label)")
        XCTAssertTrue(first.label.hasSuffix(", in \(Self.bookTitle)"), "The first result doesn't end with its book: \(first.label)")
        keepScreenshot(of: app, named: "Search Library with results")

        let row = app.buttons.matching(NSPredicate(format: "label == %@", first.label)).firstMatch
        XCTAssertTrue(row.appears(within: Self.patience), "The first result isn't there to tap")
        tap(row, until: app.buttons["Play"], in: app, what: "the first result")
        XCTAssertEqual(app.buttons["Play"].label, "Play", "The book started to play after a jump")

        // Book content follows the move a moment later: look for the word,
        // for at most a minute.
        var text = ""
        let deadline = Date().addingTimeInterval(Self.patience)
        while Date() < deadline {
            text = try bookContent(in: app)
            if text.contains(Self.word) { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTAssertTrue(text.contains(Self.word), "Book content doesn't hold \(Self.word) after the jump; it begins: \(text.prefix(200))")

        // Back from the book: Search Library again, the result still listed.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars[Self.title].appears(within: Self.patience), "Back didn't return to Search Library:\n\(app.debugDescription)")
        XCTAssertTrue(row.appears(within: Self.patience), "The results were gone after the book")
    }

    /// Match Case: the word typed in small letters finds the book's
    /// "Cheshire" until the switch is on; then nothing matches; turned off,
    /// the matches come back.
    func testMatchCaseKeepsOnlyTheMatchesWrittenAsTyped() throws {
        let app = try searchTheLibrary(for: Self.word.lowercased(), environment: Self.withoutAnimations)
        _ = try waitForStatus(holding: " in 1 book", in: app)

        let matchCase = app.switches["Match Case"].firstMatch
        XCTAssertTrue(matchCase.appears(within: Self.patience), "No Match Case switch:\n\(app.debugDescription)")
        press(switch: matchCase, expecting: true, in: app)
        let none = try waitForStatus(holding: "No matches", in: app)
        XCTAssertFalse(none.contains { $0.label.hasPrefix(Self.bookTitle + ", by") }, "A book's heading stayed with no matches: \(Self.describe(none))")

        press(switch: matchCase, expecting: false, in: app)
        _ = try waitForStatus(holding: " in 1 book", in: app)
    }

    // MARK: - The audit

    /// The screen with results passes Apple's audit, with the keyboard put
    /// away by its own Search key, as a person puts it away. The system's
    /// title is accepted as on every screen, and Dynamic Type findings are
    /// reported and not failed, as on the Search in Book sheet, whose parts
    /// these are.
    ///
    /// The field's clipped text is accepted as Add Feed's address field's
    /// is (`Accepted.clippedField`). Train 1212-1826 (run 49040158967) found
    /// "Text of this SwiftUI.UIKitTextField may be clipped at larger Dynamic
    /// Type sizes" on it, with "Cheshire" typed (DR01's check). A one-line
    /// field shows the end of a longer text by scrolling it, and VoiceOver and
    /// braille read the text and the placeholder whole. The field's font
    /// grows with the text size, which `PhoneTextFieldScalingTests` measures.
    /// Unproven: which text the audit judged. It is most likely the Mac's
    /// placeholder, "Text to find in every book", which is longer than
    /// Search in Book's, whose field was not flagged.
    func testSearchLibraryPassesTheAudit() throws {
        let app = try searchTheLibrary(for: Self.word)
        _ = try waitForStatus(holding: " in 1 book", in: app)
        let searchKey = app.keyboards.buttons["Search"]
        if searchKey.waitForExistence(timeout: 5) {
            searchKey.tap()
        }
        if !app.keyboards.firstMatch.waitForNonExistence(timeout: 10) {
            let note = XCTAttachment(string: "The keyboard was still up when the screen was audited.")
            note.lifetime = .keepAlways
            add(note)
        }
        try audit(
            app, screen: "Search Library", informing: .dynamicType,
            accepting: [
                .navigationTitle(Self.title), .scrolledPastTheEdge, .swiftUITextField(Self.fieldLabel), .clippedField(Self.fieldLabel),
            ]
        )
    }
}
