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

    // MARK: - Following the Speech (Phase 2)

    /// The three settings start as the plan has them: the word highlighted,
    /// VoiceOver left alone, and Play from where speech stopped. Each is
    /// kept, and the coordinator reads all three as one value.
    func testTheFollowingSettingsStartAsPlannedAndAreKept() {
        let defaults = makeSandboxedPreferences("following-settings")
        let model = settings(on: defaults)
        XCTAssertTrue(model.highlightsEachWord)
        XCTAssertFalse(model.movesVoiceOverToSpokenParagraph)
        XCTAssertFalse(model.playsFromVoiceOverPlace)
        XCTAssertEqual(model.formattedTextFollowing, FormattedTextFollowPolicy.Following())

        model.highlightsEachWord = false
        model.movesVoiceOverToSpokenParagraph = true
        model.playsFromVoiceOverPlace = true
        let expected = FormattedTextFollowPolicy.Following(
            highlightsEachWord: false, movesVoiceOver: true, playsFromVoiceOverPlace: true
        )
        XCTAssertEqual(model.formattedTextFollowing, expected)
        XCTAssertEqual(settings(on: defaults).formattedTextFollowing, expected, "the settings were not kept")
        XCTAssertEqual(defaults.object(forKey: "highlightsEachWord") as? Bool, false)
        XCTAssertEqual(defaults.object(forKey: "playsFromVoiceOverPlace") as? Bool, true)
        XCTAssertEqual(defaults.object(forKey: "movesVoiceOverToSpokenParagraph") as? Bool, true)
    }

    /// Highlight each word and Move VoiceOver to the spoken paragraph are
    /// published, so an open reader's formatted text follows them at once.
    func testTheFollowingSettingsThatOpenReadersShowArePublished() {
        let model = settings(on: makeSandboxedPreferences("following-published"))
        var changes = 0
        let watching = model.objectWillChange.sink { changes += 1 }
        defer { watching.cancel() }
        model.highlightsEachWord = false
        XCTAssertGreaterThanOrEqual(changes, 1, "Highlight each word's change was not published")
        changes = 0
        model.movesVoiceOverToSpokenParagraph = true
        XCTAssertGreaterThanOrEqual(changes, 1, "Move VoiceOver to the spoken paragraph's change was not published")
    }

    /// Highlight each word and Play from VoiceOver's place travel in
    /// config.json; Move VoiceOver to the spoken paragraph stays on this
    /// device, as how the text is shown does, with the key it starts from
    /// on the iPhone.
    func testWhichFollowingSettingsConfigJSONCarries() throws {
        let portability = ConfigService.AppConfig.Portability.self
        for key in ["highlightsEachWord", "playsFromVoiceOverPlace"] {
            XCTAssertTrue(portability.mirrored.contains { $0.storeKey == key && $0.field == key }, key)
            XCTAssertFalse(portability.localStoreKeys.contains(key), key)
        }
        let local = FormattedTextFollowPolicy.movesVoiceOverPreference.key
        XCTAssertEqual(local, "movesVoiceOverToSpokenParagraph")
        XCTAssertTrue(portability.localStoreKeys.contains(local))
        XCTAssertFalse(portability.mirrored.contains { $0.storeKey == local || $0.field == local })
        XCTAssertFalse(portability.fileOnly.contains(local))
        XCTAssertFalse(portability.localFields.contains(local))

        let named = try JSONDecoder().decode(
            ConfigService.AppConfig.self,
            from: Data(#"{"highlightsEachWord": false, "playsFromVoiceOverPlace": true}"#.utf8)
        )
        XCTAssertEqual(named.highlightsEachWord, false)
        XCTAssertEqual(named.playsFromVoiceOverPlace, true)
        let silent = try JSONDecoder().decode(ConfigService.AppConfig.self, from: Data("{}".utf8))
        XCTAssertNil(silent.highlightsEachWord, "a file that names no choice must leave the device's own")
        XCTAssertNil(silent.playsFromVoiceOverPlace)
    }

    /// On an iPhone whose Follow in Braille was on, the settings model
    /// starts with Move VoiceOver to the spoken paragraph on, and the
    /// person's later choice is the one kept.
    func testTheSettingsModelCarriesFollowInBraille() {
        let defaults = makeSandboxedPreferences("following-carried")
        defaults.set(true, forKey: "phoneFollowInBraille")
        let model = settings(on: defaults)
        XCTAssertTrue(model.movesVoiceOverToSpokenParagraph, "Follow in Braille's choice was not carried")
        model.movesVoiceOverToSpokenParagraph = false
        XCTAssertFalse(settings(on: defaults).movesVoiceOverToSpokenParagraph)
    }

    /// The settings' words, and the Formatted Text section's header.
    func testTheFollowingSettingsWords() {
        XCTAssertEqual(BookContentWording.settingsSection, "Formatted Text")
        XCTAssertEqual(BookContentWording.highlightEachWordTitle, "Highlight each word")
        XCTAssertEqual(
            BookContentWording.highlightEachWordHint,
            "In formatted text, marks the word being spoken as well as its sentence."
        )
        XCTAssertEqual(BookContentWording.moveVoiceOverTitle, "Move VoiceOver to the spoken paragraph")
        XCTAssertEqual(
            BookContentWording.moveVoiceOverHint,
            "While VoiceOver is in the book's text, moves it on with the speech. "
                + "Once VoiceOver leaves the text, it stays where you put it."
        )
        XCTAssertEqual(BookContentWording.playFromVoiceOverTitle, "Play from VoiceOver's place")
        XCTAssertEqual(
            BookContentWording.playFromVoiceOverHint,
            "While the book is paused and VoiceOver is in formatted text, the Play / Pause command plays from VoiceOver's paragraph."
        )
        XCTAssertEqual(
            BookContentWording.playFromVoiceOverPhoneHint,
            "While the book is paused and VoiceOver is in formatted text, a two-finger double tap plays from VoiceOver's paragraph."
        )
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
