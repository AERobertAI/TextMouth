import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// How a reader shows a book's text (FR78): the choice among Formatted
/// Text, Plain Text, and Hidden, where it is kept, what the switching key
/// makes of it, its words, and its shortcut action.
@MainActor
final class BookContentModeTests: XCTestCase {
    /// A settings model on `defaults` that starts no services and posts to a
    /// notification center of its own.
    private func settings(on defaults: UserDefaults) -> SettingsViewModel {
        SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: defaults)
    }

    // MARK: - The Choice

    /// A device starts with Plain Text, each choice reads back as it was
    /// saved, and a value this version does not know reads as Plain Text.
    func testThePreferenceStartsPlainAndRoundTrips() {
        let defaults = makeSandboxedPreferences("bookContentMode")
        let preference = BookContentMode.preference
        XCTAssertEqual(preference.key, "bookContentMode")
        XCTAssertEqual(preference.read(from: defaults), .plain)
        for mode in BookContentMode.allCases {
            preference.write(mode, to: defaults)
            XCTAssertEqual(preference.read(from: defaults), mode)
            XCTAssertEqual(defaults.string(forKey: "bookContentMode"), mode.rawValue)
        }
        XCTAssertEqual(BookContentMode.allCases.map(\.rawValue), ["plain", "formatted", "hidden"])
        defaults.set("a later version's way", forKey: "bookContentMode")
        XCTAssertEqual(preference.read(from: defaults), .plain)
        defaults.set(7, forKey: "bookContentMode")
        XCTAssertEqual(preference.read(from: defaults), .plain)
    }

    /// The settings model starts with the saved choice, saves each change,
    /// and publishes it, so open readers follow at once.
    func testTheSettingsModelKeepsAndPublishesTheChoice() {
        let defaults = makeSandboxedPreferences("bookContentMode-model")
        let model = settings(on: defaults)
        XCTAssertEqual(model.bookContentMode, .plain)

        var changes = 0
        let watching = model.objectWillChange.sink { changes += 1 }
        defer { watching.cancel() }
        model.bookContentMode = .formatted
        XCTAssertGreaterThanOrEqual(changes, 1, "the change was not published")
        XCTAssertEqual(defaults.string(forKey: "bookContentMode"), "formatted")
        XCTAssertEqual(settings(on: defaults).bookContentMode, .formatted)

        model.bookContentMode = .hidden
        XCTAssertEqual(settings(on: defaults).bookContentMode, .hidden)
    }

    /// The choice is kept on this device alone: listed as machine-local,
    /// and neither mirrored in config.json nor a field of it.
    func testTheChoiceNeverReachesConfigJSON() {
        let portability = ConfigService.AppConfig.Portability.self
        let key = BookContentMode.preference.key
        XCTAssertTrue(portability.localStoreKeys.contains(key))
        XCTAssertFalse(portability.mirrored.contains { $0.storeKey == key || $0.field == key })
        XCTAssertFalse(portability.fileOnly.contains(key))
        XCTAssertFalse(portability.localFields.contains(key))
    }

    /// The switching key shows Plain Text from Formatted Text, and
    /// Formatted Text from Plain Text and from Hidden.
    func testTheSwitch() {
        XCTAssertEqual(BookContentMode.plain.switched, .formatted)
        XCTAssertEqual(BookContentMode.formatted.switched, .plain)
        XCTAssertEqual(BookContentMode.hidden.switched, .formatted)
    }

    /// An audiobook always shows Plain Text; a text book shows the choice.
    func testAnAudiobookStaysPlain() {
        for mode in BookContentMode.allCases {
            XCTAssertEqual(mode.shown(forAudiobook: true), .plain)
            XCTAssertEqual(mode.shown(forAudiobook: false), mode)
        }
    }

    // MARK: - The Words

    /// What the switch says, what a page break is called, and the lines
    /// shown when the highlights cannot follow and when no page can be shown.
    func testTheWords() {
        XCTAssertEqual(BookContentWording.formattedText, "Formatted text")
        XCTAssertEqual(BookContentWording.plainText, "Plain text")
        XCTAssertEqual(BookContentWording.pageBreak, "page break")
        XCTAssertEqual(BookContentWording.cannotFollow, "Formatted text can't follow the speech in this chapter.")
        XCTAssertEqual(BookContentWording.cannotShow, "Formatted text can't be shown.")
        // The switch says the new text's name by the button's words, which
        // FormattedTextCommandsTests holds; it never chooses Hidden.
        for mode in BookContentMode.allCases {
            XCTAssertNotEqual(BookContentWording.value(for: mode.switched), BookContentWording.hidden)
        }
    }

    // MARK: - The Action

    /// The switching action: its name, group, notification, key
    /// (Option-Command-R), and the reader windows it works in.
    func testTheSwitchingAction() {
        let action = ShortcutAction.switchBookContent
        XCTAssertEqual(action.rawValue, "Switch Formatted and Plain Text")
        XCTAssertEqual(action.title, "Switch Formatted and Plain Text")
        XCTAssertEqual(action.category, "Panels")
        XCTAssertEqual(action.notificationName, .switchBookContent)
        XCTAssertEqual(ShortcutAction.defaultBindings[action], [KeyBinding(key: "r", command: true, option: true)])
        XCTAssertEqual(action.defaultScope, .reader)
        XCTAssertFalse(action.isKeyEquivalent)
        XCTAssertNil(KeyBinding(key: "r", command: true, option: true).systemCommand)
    }
}
