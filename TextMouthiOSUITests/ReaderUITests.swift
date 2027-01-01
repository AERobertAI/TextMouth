import XCTest

/// The reader, as XCUITest reads it in the simulator, opened on a text book
/// sent to the app: its 21 elements in the spec's order (under "VoiceOver's
/// order"), what its controls hold before anything is pressed, and Apple's
/// accessibility audit. Nothing that sounds is pressed here: Play, which plays,
/// is pressed in `PlaybackUITests` (it runs only where sound is allowed), and
/// Where Am I? speaks, so no test presses it. Book Actions and Show text as,
/// which are silent, are pressed.
final class ReaderUITests: TextMouthUITestCase {
    /// Only settled screens are looked at (`TextMouthUITestCase.showsAnimations`).
    override class var showsAnimations: Bool { false }

    /// The reader's elements after Back and the title, in the spec's order:
    /// Book content, then Skip backward, Play, and Skip forward (FR54), then
    /// the grid, with Previous in Folder and Next in Folder after Book
    /// Actions (FR88) and Show text as last (FR78). A skip button's label
    /// names the unit, so only its start is fixed.
    static let controls = [
        "Book content", "Skip backward…", "Play", "Skip forward…",
        "Where Am I?", "Navigation unit", "Speed",
        "Add bookmark", "Bookmarks", "Headings",
        "Go To", "Return to previous reading position", "Book Actions",
        "Previous in Folder", "Next in Folder",
        "Show text as",
    ]

    /// Labels gone from the reader: the heading buttons, for everyone (FR54).
    /// And the Reading List's two moves, which a book opened any other way
    /// than from the Reading List does not show (FR88), as this one is.
    static let goneControls = ["Previous Heading", "Next Heading", "Previous in Reading List", "Next in Reading List"]

    /// The items of the Book Actions menu, in its order (FR51, FR54).
    static let bookActionItems = ["Search in Book", "Sleep Timer", "Book Settings", "Export this book"]

    /// The reader opens on the book, titled with it, with Back first and its
    /// controls in the spec's order after the title.
    func testTheReaderHasTheSpecsOrder() throws {
        let app = try appToRead(on: .reader)
        let bar = app.navigationBars[Self.bookTitle]
        XCTAssertTrue(bar.waitForExistence(timeout: Self.patience), "The reader isn't titled with the book:\n\(app.debugDescription)")
        XCTAssertEqual(bar.buttons.firstMatch.label, "Library", "Back is named for where it goes")

        let elements = try elementsInOrder(of: app)
        assertOrder(["Library", Self.bookTitle] + Self.controls, in: elements)
        for gone in Self.goneControls {
            XCTAssertFalse(elements.contains { $0.label == gone }, "\(gone) is still on the reader: \(Self.describe(elements))")
        }
        keepScreenshot(of: app, named: "Reader")
        handBack(app, on: .reader)
    }

    /// Before anything is pressed: Play says "Play" with no value, a text
    /// book moves by sentence, no timer shows (FR51), no bookmark is counted,
    /// and Book content holds the book's text from its place.
    func testTheControlsHoldTheirFirstValues() throws {
        let app = try launchIntoTheReader()
        let play = app.buttons["Play"]
        XCTAssertEqual(play.label, "Play")
        XCTAssertTrue((play.value as? String ?? "").isEmpty, "Play's value: \(String(describing: play.value))")

        let elements = try elementsInOrder(of: app)
        func value(of label: String) -> String? {
            elements.first { $0.label == label }?.value
        }
        XCTAssertEqual(value(of: "Navigation unit"), "Sentence")
        // Go To says the place, its time at least (FR50).
        XCTAssertFalse((value(of: "Go To") ?? "").isEmpty, "Go To says no place: \(Self.describe(elements))")
        XCTAssertFalse(elements.contains { $0.label == "Sleep Timer" }, "A Sleep Timer shows with no timer running: \(Self.describe(elements))")
        XCTAssertTrue((value(of: "Bookmarks") ?? "").isEmpty, "No bookmark yet: \(value(of: "Bookmarks") ?? "")")
        XCTAssertTrue(elements.contains { $0.label.hasPrefix("Skip forward") && $0.label.hasSuffix("Sentence") }, "The skips don't name the unit")

        let text = try XCTUnwrap(value(of: "Book content"), "Book content holds no text")
        XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Book content is blank")
        XCTAssertLessThanOrEqual(text.count, 20_000, "More than the passage's limit")
        handBack(app, on: .reader)
    }

    /// Book content is one element, one swipe for VoiceOver (FR48): nothing
    /// labeled stands between it and Play's row, which begins with Skip
    /// backward (FR54), as a paragraph of its own would, and it is the
    /// screen's main area, taller than Play.
    ///
    /// The text view's own scroll bars ("Vertical scroll bar, 5 pages", train
    /// 1127-1548) are in XCUITest's tree, which also lists what lies inside
    /// an element, as it lists a cell's labels. VoiceOver stops at an element
    /// and never visits what is inside it, so the bars are passed over only
    /// where they are Book content's own descendants, as this checks: beside
    /// it, they would be stops of their own.
    func testBookContentIsOneElementAndTheMainArea() throws {
        let app = try appToRead(on: .reader)
        let content = try XCTUnwrap(Self.snapshot(labeled: "Book content", in: try app.snapshot()), "No Book content")
        let inside = Self.labeledDescendants(of: content)
        XCTAssertTrue(
            inside.allSatisfy { $0.contains("scroll bar") },
            "Something besides its scroll bars inside Book content: \(inside)"
        )
        let elements = try elementsInOrder(of: app)
        let index = try XCTUnwrap(elements.firstIndex { $0.label == "Book content" }, "No Book content")
        // What follows Book content once its own descendants are passed.
        let next = index + 1 + inside.count
        let after = elements.indices.contains(next) ? elements[next].label : "nothing"
        XCTAssertTrue(after.hasPrefix("Skip backward"), "The element after Book content: \(Self.describe(elements))")
        let play = try XCTUnwrap(elements.first { $0.label == "Play" })
        XCTAssertGreaterThan(elements[index].frame.height, play.frame.height, "Book content is smaller than Play")
        handBack(app, on: .reader)
    }

    // MARK: - Printed Pages in an Audiobook (PG14)

    /// A DAISY 2.02 audiobook sent to the app as a ZIP. The phone must
    /// offer the publisher's page label alongside the recording's time.
    /// Take the starting page by its button so no typing or sound is needed.
    func testGoToPageInADaisyAudiobook() throws {
        // An archive may hold several books, so its import ends in the Library. The book opens from its row.
        let app = try launch(sendingBookAt: printedPagesBook())
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Bookbinding")).firstMatch
        XCTAssertTrue(row.appears(within: Self.patience), "The book never came into the Library:\n\(app.debugDescription)")
        row.tap()
        waitForTheReader(in: app)
        _ = try openReaderSheet("Go To", titled: "Go To", waitingFor: "Cancel", in: app)
        let page = app.textFields["Page"]
        let jump = app.buttons["Jump to page"]
        XCTAssertTrue(app.textFields["Time in the recording"].appears(within: Self.patience))
        // The keyboard is in Time, the last field in an audiobook.
        // Scroll to the first field if the keyboard has put it above us.
        if !page.exists || !page.isHittable { app.swipeDown() }
        XCTAssertTrue(page.appears(within: Self.patience), "No Page field in Go To:\n\(app.debugDescription)")
        XCTAssertEqual(page.value as? String, "iv")
        guard jump.becomesHittable(within: Self.patience) else {
            return XCTFail("No Jump to page:\n\(app.debugDescription)")
        }
        jump.tap()
        XCTAssertTrue(app.navigationBars["Go To"].disappears(within: Self.patience))
        // The button tells VoiceOver both the Roman numeral and the
        // highest printed number, even though there are only two marks.
        let goTo = app.buttons["Go To"]
        XCTAssertTrue(goTo.becomesHittable(within: Self.patience))
        let place = try XCTUnwrap(goTo.value as? String)
        XCTAssertTrue(place.hasPrefix("Page iv of 84"), place)
    }

    /// Make the book from a silent WAV, its navigation and two phrases.
    private func printedPagesBook() throws -> String {
        let track = try writeSilentWAV(named: "reading.wav", seconds: 8)
        let folder = URL(fileURLWithPath: track).deletingLastPathComponent()
        let ncc = """
        <html><head><title>Bookbinding</title><meta name="dc:title" content="Bookbinding"/>
        <meta name="ncc:multimediaType" content="audioNcc"/></head><body>
        <h1><a href="reading.smil#start">Binding</a></h1>
        <span class="page-front"><a href="reading.smil#start">iv</a></span>
        <span class="page-normal"><a href="reading.smil#p84">84</a></span>
        </body></html>
        """
        let smil = """
        <smil><body><seq>
        <par id="start"><audio src="reading.wav" clip-begin="npt=0s" clip-end="npt=4s"/></par>
        <par id="p84"><audio src="reading.wav" clip-begin="npt=4s" clip-end="npt=8s"/></par>
        </seq></body></smil>
        """
        try Data(ncc.utf8).write(to: folder.appendingPathComponent("ncc.html"))
        try Data(smil.utf8).write(to: folder.appendingPathComponent("reading.smil"))
        return try writeZipToSend(ofFolder: folder, named: "Bookbinding.zip")
    }

    // MARK: - Show Text By (FR95)

    /// In a book of three pages, Show text by comes after Show text as while
    /// the text is formatted, and only then. With "Page" the text holds one
    /// page's words; Next page and Previous page, the page's own buttons, show
    /// its neighbors, and "Chapter" shows them all again. The book stays paused.
    func testShowTextByShowsOnePageAtATime() throws {
        let words = ["The ferry left the north pier at seven.", "Nobody on the far bank looked up.", "The band went home."]
        // A form feed begins each page after the first.
        let book = try writeFileToSend(named: "Show Pages Sample.txt", data: Data(words.joined(separator: "\n\n\u{0C}").utf8))
        let app = try launchIntoTheReader(sendingBookAt: book)
        let amount = app.buttons["Show text by"]
        XCTAssertFalse(amount.exists, "Show text by is on the screen with the plain text")
        try showFormattedText(byPage: true, in: app)

        let web = app.webViews.firstMatch
        /// Waits for the page of `words[index]`, and checks that no other shows.
        func assertShows(_ index: Int, _ what: String) {
            XCTAssertTrue(web.staticTexts[words[index]].waitForExistence(timeout: Self.patience), "\(what):\n\(app.debugDescription)")
            for (other, text) in words.enumerated() where other != index {
                XCTAssertFalse(web.staticTexts[text].exists, "\(what), page \(other + 1) shows too")
            }
        }
        /// Taps the page's own button `name`, once, with all of it below the bar. Pressing Show text by scrolls the reader down
        /// and leaves the page partly under the bar, which took the tap meant for Next page (merged-iphone-1, December 25,
        /// 2026): XCTest can't tell that something covers a button of a web page.
        func turnThePage(by name: String) throws {
            let button = web.buttons[name]
            try swipe(to: button, towardTheEnd: false, in: app)
            button.tap()
        }
        assertShows(0, "By the page")
        XCTAssertFalse(web.buttons["Previous page"].exists, "The first page has Previous page")
        for index in 1...2 {
            try turnThePage(by: "Next page")
            assertShows(index, "After Next page")
        }
        XCTAssertFalse(web.buttons["Next page"].exists, "The last page has Next page")
        try turnThePage(by: "Previous page")
        assertShows(1, "After Previous page")
        keepScreenshot(of: app, named: "Formatted text, one page")

        try press(amount, expecting: "Chapter", in: app)
        XCTAssertTrue(web.staticTexts[words[2]].waitForExistence(timeout: Self.patience), "The chapter did not come back")
        for text in words {
            XCTAssertTrue(web.staticTexts[text].exists, "The chapter lacks: \(text)")
        }
        XCTAssertFalse(web.buttons["Next page"].exists, "A chapter has Next page")

        try press(app.buttons["Show text as"], expecting: "Hidden", in: app)
        XCTAssertFalse(amount.exists, "Show text by is on the screen with no text")
    }

    // MARK: - Show Text As (FR78)

    /// The text book Show text as is tried on, its title its file's name.
    /// Alice opens on its cover, a chapter with one picture and no words,
    /// where neither way of showing the text has any to find, so this book's
    /// first chapter is words alone.
    private static let sampleTitle = "Show Text Sample"
    /// Its text: two paragraphs, so the formatted text holds two blocks.
    private static let sampleText = """
        The ferry left the north pier at seven, its deck stacked with crates of oranges.

        On the far bank a brass band was tuning up for the evening.

        """

    /// Show text as starts at "Plain text" and each press shows the book's
    /// text the next way, in Book content's place:
    /// - "Formatted text": a web view holding the book's own words (its
    ///   first text is found in what the plain text held), before Play's row;
    /// - "Hidden": no text at all, and every other control in its place;
    /// - "Plain text" again: the screen as it began.
    /// Play is reached in each. Nothing here sounds: the book stays paused.
    func testShowTextAsGoesThroughItsThreeWays() throws {
        let book = try writeFileToSend(named: "\(Self.sampleTitle).txt", data: Data(Self.sampleText.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book)
        let button = try showTextAsButton(in: app)
        XCTAssertEqual(button.value as? String, "Plain text", "Show text as does not start at Plain text")
        let plainElements = try elementsInOrder(of: app)
        let plain = try XCTUnwrap(plainElements.first { $0.label == "Book content" }?.value, "Book content holds no text")

        // Formatted text.
        try press(button, expecting: "Formatted text", in: app)
        let web = app.webViews.firstMatch
        XCTAssertTrue(web.appears(within: Self.patience), "No web view for the formatted text:\n\(app.debugDescription)")
        let firstText = web.staticTexts.firstMatch
        XCTAssertTrue(firstText.waitForExistence(timeout: Self.patience), "The formatted text holds no words:\n\(app.debugDescription)")
        let words = Self.squeezed(firstText.label)
        print("FORMATTED_UI texts=\(web.staticTexts.count) firstLength=\(words.count)")
        XCTAssertFalse(words.isEmpty, "The formatted text's first element has no words")
        XCTAssertTrue(
            Self.squeezed(plain).contains(words),
            "The formatted text's first words are not the book's: \(words.prefix(120))"
        )
        XCTAssertFalse(app.textViews["Book content"].exists, "The plain text shows beside the formatted text")
        let formatted = try elementsInOrder(of: app)
        assertOrder([firstText.label] + Self.controls.dropFirst(), in: formatted)
        XCTAssertTrue(app.buttons["Play"].exists, "No Play under the formatted text")
        XCTAssertGreaterThan(web.frame.height, app.buttons["Play"].frame.height, "The formatted text is smaller than Play")
        keepScreenshot(of: app, named: "Formatted text")

        // Hidden.
        try press(button, expecting: "Hidden", in: app)
        XCTAssertFalse(app.webViews.firstMatch.exists, "The formatted text still shows while hidden")
        XCTAssertFalse(app.textViews["Book content"].exists, "The plain text shows while hidden")
        let hidden = try elementsInOrder(of: app)
        XCTAssertFalse(hidden.contains { $0.label == "Book content" }, "Book content is on the screen while hidden: \(Self.describe(hidden))")
        assertOrder(["Library", Self.sampleTitle] + Self.controls.dropFirst(), in: hidden)
        XCTAssertTrue(app.buttons["Play"].isHittable, "Play cannot be reached with the text hidden")
        keepScreenshot(of: app, named: "Text hidden")

        // Plain text again.
        try press(button, expecting: "Plain text", in: app)
        XCTAssertTrue(app.textViews["Book content"].waitForExistence(timeout: Self.patience), "The plain text did not come back")
        assertOrder(["Library", Self.sampleTitle] + Self.controls, in: try elementsInOrder(of: app))
        XCTAssertTrue(app.buttons["Play"].exists)
    }

    // MARK: - A Book Whose File Is Gone (FR115)

    /// A text book whose file was deleted opens from the text TextMouth
    /// saved, and says so after its last control: no control goes, or moves,
    /// for the line.
    func testABookWhoseFileIsGoneSaysSoAfterItsControls() throws {
        let title = "Harbor List \(UUID().uuidString.prefix(8))"
        let book = try writeFileToSend(named: "\(title).txt", data: Data(Self.sampleText.utf8))
        let app = try launchIntoTheReader(sendingBookAt: book)
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        try Self.deleteImportedFile(named: "\(title).txt")

        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        tap(row, until: app.buttons["Play"], in: app, what: "the book's row")

        let note = "This book's file isn't on this iPhone. TextMouth is reading the text it saved."
        XCTAssertTrue(app.staticTexts[note].appears(within: Self.patience), "The reader doesn't say the file is gone:\n\(app.debugDescription)")
        assertOrder(["Library", title] + Self.controls + [note], in: try elementsInOrder(of: app))
        keepScreenshot(of: app, named: "Reader without the book's file")
    }

    /// Deletes the file named `name` from the package the app imported it into.
    private static func deleteImportedFile(named name: String) throws {
        let imported = try importedFiles(named: name)
        XCTAssertEqual(imported.count, 1, "The book's file in the app's library: \(imported.map(\.path))")
        for file in imported { try FileManager.default.removeItem(at: file) }
    }

    /// `text` with each run of white space made one space, and none at its
    /// ends: a paragraph's words whatever its line breaks.
    private static func squeezed(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // MARK: - Reading the Tree

    /// The first element labeled `label` in `root`'s tree, depth first.
    private static func snapshot(labeled label: String, in root: any XCUIElementSnapshot) -> (any XCUIElementSnapshot)? {
        var stack: [any XCUIElementSnapshot] = [root]
        while let next = stack.popLast() {
            if next.label == label { return next }
            stack.append(contentsOf: next.children.reversed())
        }
        return nil
    }

    /// The labels of `root`'s descendants that have one, depth first, as
    /// `elementsInOrder(of:)` lists them after `root`.
    private static func labeledDescendants(of root: any XCUIElementSnapshot) -> [String] {
        var found: [String] = []
        var stack = Array(root.children.reversed())
        while let next = stack.popLast() {
            if !next.label.isEmpty { found.append(next.label) }
            stack.append(contentsOf: next.children.reversed())
        }
        return found
    }

    /// Book Actions opens a menu of Search in Book, Sleep Timer, Book Settings,
    /// and Export this book, then Go to Spoken Passage, Search Library and last Speak Info and Speak Full Info (FR86), in that
    /// order. None of the reader's commands is on the reader by itself, and Book Settings in the menu opens its
    /// sheet (FR51, FR112).
    func testBookActionsOpensItsMenu() throws {
        let app = try appToRead(on: .reader)
        let before = try elementsInOrder(of: app)
        for item in Self.bookActionItems + SpeakInfoUITests.commands {
            XCTAssertFalse(before.contains { $0.label == item }, "\(item) is loose in the reader: \(Self.describe(before))")
        }
        tap(app.buttons["Book Actions"], until: app.buttons["Book Settings"], in: app, what: "Book Actions")
        XCTAssertFalse(app.buttons["Release Media Controls"].exists, "This book has never played")
        XCTAssertFalse(app.buttons["Sync Now"].exists, "Sync is off")
        // A text label alone would satisfy the order check. Both commands
        // must be buttons, though pressing either would speak aloud.
        for command in SpeakInfoUITests.commands {
            XCTAssertTrue(app.buttons[command].appears(within: Self.patience), "No \(command) button in Book Actions")
        }
        assertOrder(Self.bookActionItems + ["Go to Spoken Passage", "Search Library…"] + SpeakInfoUITests.commands, in: try elementsInOrder(of: app))
        keepScreenshot(of: app, named: "Book Actions")
        app.buttons["Book Settings"].tap()
        XCTAssertTrue(
            app.navigationBars["Book Settings"].appears(within: Self.patience),
            "Book Settings in the menu opened no sheet:\n\(app.debugDescription)"
        )
        closeSheet(titled: "Book Settings", with: "Done", in: app)
        handBack(app, on: .reader)
    }

    /// Q91. UIKit leaves Book Actions open through automatic advance.
    /// Each press must keep the book the listener chose. Inspect the
    /// actual sheets without saving, typing, or starting audio.
    func testBookActionsDuringAutomaticAdvance() throws {
        #if !targetEnvironment(simulator)
        try XCTSkipIf(true, "Only the simulator shares the test's folder with the app")
        #endif
        let first = "Arrival board", second = "Ticket office"
        let files = [first, second].map { (name: "\($0).txt", data: Data("Notice for the \($0).".utf8)) }
        let archive = try writeFileToSend(named: "Station notices.tar", data: Self.tarArchive(of: files))
        let notes = try noteFolder()
        let app = try launch(sendingBookAt: archive, environment: ["TEXTMOUTH_UI_BOOK_ACTIONS": notes.path])
        let question = app.navigationBars["Create Folder for Imported Books?"]
        XCTAssertTrue(question.appears(within: Self.patience), app.debugDescription)
        app.buttons["No Thanks"].tap()
        XCTAssertTrue(question.disappears(within: Self.patience))
        tap(button(beginning: first, in: app), until: app.buttons["Play"], in: app, what: first)
        waitForTheReader(in: app)
        var read = Set<URL>()

        // Take turns as the two books. Each command comes from a menu made
        // while the first of the pair was still on screen.
        var from = first, to = second
        let sheets = ["Edit Text…", Self.bookSettings, "Export this book", "Protect with Password…"]
        let needReader = ["Search in Book", "Sleep Timer"]
        for item in sheets + needReader + ["Search Library…"] {
            XCTAssertTrue(app.navigationBars[from].waitForExistence(timeout: Self.patience), app.debugDescription)
            let command = app.buttons[item]
            openBookActions(until: command, in: app)
            XCTAssertTrue(command.isHittable, "No \(item) before the move")
            try Data(from.utf8).write(to: notes.appendingPathComponent("advance"), options: .atomic)
            let deadline = Date().addingTimeInterval(Self.patience)
            while try !newNotes(in: notes, since: &read).contains("loaded \(to)") {
                guard Date() < deadline else { return XCTFail("No advance from \(from) to \(to) for \(item)\n\(app.debugDescription)") }
                Thread.sleep(forTimeInterval: 0.1)
            }
            // A command that brings its book back can open the same
            // book's menu next. Require another explicit advance.
            try Data().write(to: notes.appendingPathComponent("advance"), options: .atomic)
            try waitUntilStill(app)
            guard command.isHittable else { return XCTFail("Lost \(item) on the way from \(from) to \(to)\n\(app.debugDescription)") }
            keepScreenshot(of: app, named: "Q91 before \(item)")
            command.tap()
            let destination = try destinationOfMenuItem(item, in: app, books: [from, to])
            // Search Library has no book in its title. Check the same
            // chosen row at dispatch as well as what actually opened.
            let chosen = try newNotes(in: notes, since: &read)
            XCTAssertTrue(chosen.contains("chosen \(from)"), "\(item) from \(from) reached \(chosen)")
            XCTAssertEqual(destination, item == "Search Library…" ? "Search Library" : from, item)
            recordMenuResult("\(from) to \(to), \(item) reached \(destination)")
            if !needReader.contains(item) { swap(&from, &to) }
        }
    }

    /// Keep the observation with the test result even if the run trims its log.
    private func recordMenuResult(_ observation: String) {
        print("Q91 \(observation)")
        let record = XCTAttachment(string: observation)
        record.name = "Q91 Book Actions"
        record.lifetime = .keepAlways
        add(record)
    }

    /// Identify the book by the content of the sheet itself. The reader's
    /// title can still be in the tree behind it. Each choice is cancelled.
    private func destinationOfMenuItem(_ item: String, in app: XCUIApplication, books: [String]) throws -> String {
        let result: String
        switch item {
        case "Edit Text…":
            let area = textView(in: app)
            XCTAssertTrue(area.appears(within: Self.patience), app.debugDescription)
            let text = try XCTUnwrap(area.value as? String)
            result = try XCTUnwrap(books.first { text.contains("Notice for the \($0).") }, text)
            app.buttons["Cancel"].tap()
            XCTAssertTrue(area.disappears(within: Self.patience), app.debugDescription)
        case Self.bookSettings:
            XCTAssertTrue(app.navigationBars[item].appears(within: Self.patience), app.debugDescription)
            let labels = try elementsOfBookSettings(in: app).map(\.label)
            result = try XCTUnwrap(books.first { labels.contains("Title, \($0)") }, "\(labels)")
            closeSheet(titled: item, with: "Done", in: app)
        case "Export this book":
            XCTAssertTrue(app.buttons["Cancel"].appears(within: Self.patience), app.debugDescription)
            result = try XCTUnwrap(books.first { app.navigationBars["Export \($0)"].exists }, app.debugDescription)
            closeSheet(titled: "Export \(result)", with: "Cancel", in: app)
        case "Protect with Password…":
            XCTAssertTrue(app.secureTextFields["protect.new"].appears(within: Self.patience), app.debugDescription)
            let labels = try elementsInOrder(of: app).map(\.label)
            let panel = labels.drop { $0 != "TextMouth cannot recover a forgotten password." }
            result = try XCTUnwrap(panel.first(where: books.contains), "\(labels)")
            app.buttons["Cancel"].tap()
            XCTAssertTrue(app.secureTextFields["protect.new"].disappears(within: Self.patience), app.debugDescription)
        case "Search in Book", "Sleep Timer":
            // These commands can move or play the book. Its reader
            // must be the one under the sheet when it closes.
            let close = item == "Search in Book" ? "Back to Book" : "Close"
            XCTAssertTrue(app.buttons[close].appears(within: Self.patience), app.debugDescription)
            closeSheet(titled: item, with: close, in: app)
            XCTAssertTrue(app.buttons["Book Actions"].becomesHittable(within: Self.patience), app.debugDescription)
            result = try XCTUnwrap(books.first { app.navigationBars[$0].exists }, app.debugDescription)
        case "Search Library…":
            // The search belongs to the library. It must open even
            // though the reader that supplied its menu has closed.
            let search = app.navigationBars["Search Library"]
            XCTAssertTrue(search.appears(within: Self.patience), app.debugDescription)
            result = search.exists ? "Search Library" : "no search"
        default:
            XCTFail("No destination check for \(item)")
            result = ""
        }
        return result
    }

    /// Each control is big enough to find by touch: at least 44 points tall,
    /// Apple's smallest, as `PhoneControlButton.minimumHeight` holds them.
    func testEveryControlIsBigEnoughToTouch() throws {
        let app = try appToRead(on: .reader)
        let elements = try elementsInOrder(of: app)
        for label in Self.controls.dropFirst() {
            let prefix = label.hasSuffix("…") ? String(label.dropLast()) : label
            let control = try XCTUnwrap(elements.first { $0.label.hasPrefix(prefix) }, "No \(label)")
            XCTAssertGreaterThanOrEqual(control.frame.height, 44, "\(control.label) is \(control.frame.height) points tall")
        }
        handBack(app, on: .reader)
    }

    /// The reader passes Apple's audit, with the book loaded and paused.
    func testTheReaderPassesTheAudit() throws {
        let app = try appToRead(on: .reader)
        try audit(app, screen: "reader", accepting: [.navigationTitle(Self.bookTitle)])
        handBack(app, on: .reader)
    }
}
