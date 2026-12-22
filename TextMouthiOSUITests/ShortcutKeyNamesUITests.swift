import XCTest

/// The keys the iPhone's menus name with their commands (FR22), as XCUITest
/// reads them in the simulator. Each launch here takes a hardware keyboard to
/// be connected (`TEXTMOUTH_UI_KEYBOARD`), whatever the simulator has. Every
/// other interface test runs without one, and finds each command by its name
/// alone.
///
/// An item shows its keys as its second line, and iOS makes the one label
/// VoiceOver reads from the two. No interface test can list VoiceOver actions,
/// which name the same keys: `PhoneShortcutKeysTests` reads a control's.
/// The test of an episode's row also presses the key its menu names. It types,
/// so it runs only where nobody is listening (`requireSound`). No other test
/// here presses a shortcut or chooses a command that speaks.
///
/// **One test turns VoiceOver on**, to hear what it says for an item. It
/// follows the VoiceOver probe's rule to the letter (`VoiceOverProbeUITests`):
/// it is skipped unless a run sent by hand asks for the probe, on a GitHub
/// runner.
final class ShortcutKeyNamesUITests: TextMouthUITestCase {
    /// What makes a launch take a keyboard to be connected.
    private static let keyboard = ["TEXTMOUTH_UI_KEYBOARD": "1"]
    /// The moves that take VoiceOver past every item of the reader's Book
    /// Actions, eight for a book like this one, with a few to spare.
    private static let movesThroughTheMenu = 11
    /// Launch arguments that give Remove from Library a key of the listener's
    /// own, Shift-Command-Y, as the app's preferences keep it: data, which a
    /// launch argument writes as `<` its bytes in hexadecimal `>`.
    private static let ownRemovalKey: [String] = {
        let record = #"{"Remove from Library":[{"key":"y","command":true,"option":false,"shift":true,"control":false}]}"#
        return ["-keyboardShortcutEdits", "<\(record.utf8.map { String(format: "%02x", $0) }.joined())>"]
    }()
    /// The keys of the two commands that end every menu of a book.
    private static let spokenInfo: [(name: String, keys: String?)] = [
        ("Speak Info", "Shift + Command + I"), ("Speak Full Info", "Shift + Command + I twice"),
    ]

    /// The reader's Book Actions names the key of each command that has one.
    func testTheReadersBookActionsNameTheirKeys() throws {
        let app = try launchIntoTheReader(environment: Self.keyboard)

        tap(app.buttons["Book Actions"], until: button(beginning: "Speak Full Info", in: app), in: app, what: "Book Actions")

        let commands: [(name: String, keys: String?)] = [
            ("Search in Book", "Command + F"), ("Sleep Timer", "Shift + Command + T"), ("Voice", nil),
            ("Book Info", "Command + I"), ("Export this book", nil), ("Go to Spoken Passage", nil),
        ]
        assertItems(commands + Self.spokenInfo, in: app)
        keepScreenshot(of: app, named: "Book Actions with its keys")
    }

    /// A book's row in the Library names its commands' keys in its menu, and
    /// so does the menu of Edit Mode's toolbar, which its Select opens the way
    /// to. With no book checked, that menu's Remove is dimmed and does
    /// nothing, so it names no key.
    func testTheLibrarysMenusNameTheirKeys() throws {
        let app = try launchIntoTheReader(environment: Self.keyboard)
        tap(app.navigationBars.buttons.element(boundBy: 0), until: app.navigationBars["Library"], in: app, what: "Back")
        let row = button(beginning: "\(Self.bookTitle), by \(Self.bookAuthor)", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: Self.patience), "No row for the book:\n\(app.debugDescription)")

        row.press(forDuration: 1.5)

        let commands: [(name: String, keys: String?)] = [
            ("Book Info", "Command + I"), ("Select", nil), ("Add to Reading List", nil),
            ("Move to Folder", "Shift + Command + M"), ("Remove from Library", "Command + Delete"),
        ]
        assertItems(commands + Self.spokenInfo, in: app)
        keepScreenshot(of: app, named: "Library row with its keys")

        let actions = button(beginning: "Book Actions", in: app)
        tap(app.buttons["Select"], until: actions, in: app, what: "Select")
        tap(actions, until: button(beginning: "Remove", in: app), in: app, what: "Edit Mode's Book Actions")
        assertItems([("Add 1 book to the reading list", nil), ("Remove", "Command + Delete")], in: app)
        keepScreenshot(of: app, named: "Edit Mode's Book Actions with its keys")

        // Choosing a command that does no harm closes the menu.
        let adding = button(beginning: "Add 1 book to the reading list", in: app)
        adding.tap()
        XCTAssertTrue(adding.waitForNonExistence(timeout: Self.patience), "The menu never closed:\n\(app.debugDescription)")
        tap(app.buttons["Deselect all books"], until: app.buttons["Select all 1 book"], in: app, what: "Deselect all")
        let nothingChecked = "Remove 0 books from the library"
        let remove = button(beginning: nothingChecked, in: app)
        tap(actions, until: remove, in: app, what: "Book Actions with nothing checked")
        XCTAssertFalse(remove.isEnabled, "Remove is not dimmed with nothing checked:\n\(app.debugDescription)")
        assertItems([(nothingChecked, nil)], in: app)
    }

    /// A downloaded episode's row offers Delete Download in place of the
    /// library's removal, and names that command's key with it (B162). The key
    /// asks, then deletes the download, though the reader still has the
    /// episode open, and the feed's folder goes on listing the episode.
    ///
    /// The key is one of the listener's own: XCTest gets a letter with Command
    /// to the app, but not every other key (FU78). Command-Delete, the key it
    /// has by default, is `PhoneShortcutKeysTests`' to check.
    func testADownloadedEpisodesRowNamesTheKeyThatDeletesItsDownload() throws {
        try requireSound("Typing the feed's address, and sending the Library's keyboard shortcuts")
        let app = try launchWithTheStandInFeed(arguments: Self.ownRemovalKey, environment: Self.keyboard)
        let episode = try downloadTheNewestEpisode(in: app)

        episode.press(forDuration: 1.5)
        assertItems([("Delete Download", "Shift + Command + Y")], in: app)
        keepScreenshot(of: app, named: "Downloaded episode's row with its keys")
        try waitUntilStill(app)
        try pressHardwareEscape()
        XCTAssertTrue(
            button(beginning: "Delete Download", in: app).waitForNonExistence(timeout: Self.patience),
            "Escape left the row's menu open:\n\(app.debugDescription)"
        )
        try waitUntilStill(app)

        // Without VoiceOver, the row a key acts on is the one that typing its title reached, marked as selected.
        app.typeKey("a", modifierFlags: [])
        let marked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: episode)
        XCTAssertEqual(
            XCTWaiter().wait(for: [marked], timeout: Self.patience), .completed,
            "Typing “a” never reached the episode's row:\n\(app.debugDescription)"
        )
        app.typeKey("y", modifierFlags: [.command, .shift])
        let question = app.alerts["Delete Download?"]
        XCTAssertTrue(question.appears(within: Self.patience), "The key asked nothing on the episode's row:\n\(app.debugDescription)")
        question.buttons["Delete Download"].tap()
        XCTAssertTrue(
            button(beginning: "\(StandInFeed.newestEpisode), Not Downloaded", in: app).appears(within: Self.patience),
            "The episode is not listed as not downloaded:\n\(app.debugDescription)"
        )
    }

    /// What VoiceOver says for the items of the reader's Book Actions: each
    /// name, then its keys, once, and no key where there is none. VoiceOver's
    /// service has no rotor, so what it says for an action there, which names
    /// the same keys, stays unheard.
    func testVoiceOverSaysAnItemsNameThenItsKeys() throws {
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let (service, record) = try voiceOver(place: "menu-keys")
        let app = try launchIntoTheReader(environment: Self.keyboard)
        let last = button(beginning: "Speak Full Info", in: app)
        try turnOn(service, record: record)
        try pressUnderVoiceOver(
            app.buttons["Book Actions"], called: "Book Actions", until: { last.exists }, service: service, record: record
        )

        // iOS chooses where VoiceOver lands in the menu, so it is walked both
        // ways, further than it is long.
        var heard = listen(service, record: record, after: "the menu opened", for: 3)
        for move in 1...Self.movesThroughTheMenu {
            if let words = record.speech("moveForward \(move) in the menu", { try service.moveForward() }) { heard.append(words) }
        }
        for move in 1...Self.movesThroughTheMenu {
            if let words = record.speech("moveBackward \(move) in the menu", { try service.moveBackward() }) { heard.append(words) }
        }
        let items: [(name: String, keys: String?)] = [
            ("Search in Book", "Command + F"), ("Book Info", "Command + I"), ("Export this book", nil),
            ("Speak Full Info", "Shift + Command + I twice"),
        ]
        let shortfalls = items.compactMap { name, keys -> String? in
            // The service may write the sign as VoiceOver says it.
            let words = heard.map { $0.replacingOccurrences(of: " plus ", with: " + ") }
            guard let said = words.first(where: { $0.localizedCaseInsensitiveContains(name) }) else { return "never “\(name)”" }
            guard let keys else { return said.contains(" + ") ? "“\(said)” says a key" : nil }
            let around = said.components(separatedBy: keys)
            let isNameFirst = around.count == 2 && around[0].localizedCaseInsensitiveContains(name)
            return isNameFirst ? nil : "“\(said)” doesn't say “\(name)”, then “\(keys)” once"
        }
        XCTAssertTrue(shortfalls.isEmpty, "\(shortfalls.joined(separator: "; ")). VoiceOver said \(heard)")
    }

    /// Fails unless each item of the open menu whose name begins with one of
    /// `expected` says that name's keys once, or no key where it has none. An
    /// item's label and value are all that VoiceOver is given of it. Every
    /// shortfall is listed together, with the screen's tree.
    private func assertItems(_ expected: [(name: String, keys: String?)], in app: XCUIApplication, line: UInt = #line) {
        let shortfalls = expected.compactMap { name, keys -> String? in
            let item = button(beginning: name, in: app)
            guard item.appears(within: 10) else { return "no item “\(name)”" }
            let words = item.label + ((item.value as? String).map { ", \($0)" } ?? "")
            if let keys {
                return words.components(separatedBy: keys).count == 2 ? nil : "“\(words)” doesn't say “\(keys)” once"
            }
            return words.contains(" + ") ? "“\(words)” says a key" : nil
        }
        XCTAssertTrue(shortfalls.isEmpty, "\(shortfalls.joined(separator: "; ")):\n\(app.debugDescription)", line: line)
    }
}
