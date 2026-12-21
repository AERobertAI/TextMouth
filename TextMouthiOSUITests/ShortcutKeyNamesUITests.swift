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
/// Nothing here presses a key or chooses a command that speaks.
final class ShortcutKeyNamesUITests: TextMouthUITestCase {
    /// What makes a launch take a keyboard to be connected.
    private static let keyboard = ["TEXTMOUTH_UI_KEYBOARD": "1"]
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
    /// to.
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
