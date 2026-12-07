import AppKit
import ApplicationServices
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Save to Global Settings for an audiobook's speed (FR71): the one rule
/// for both kinds of book (`BookGlobalDefaults`), the global audio speed it
/// writes, the audiobooks that follow it, the Reset button that goes back to
/// it, and the control on the Mac's sheet as VoiceOver reads and presses it.
@MainActor
final class BookGlobalDefaultsTests: XCTestCase {
    // MARK: - The shared rule

    /// A text book's own voice, speed, and pitch are what saving copies.
    func testATextBooksVoiceSpeedAndPitchAreCopied() {
        let book = Book(
            title: "Canal Survey", format: .txt, filePath: "/tmp/survey.txt", md5Hash: UUID().uuidString,
            localVoiceID: "voice.one", localWPM: 310, localPitch: 1.3
        )
        let defaults = BookGlobalDefaults(of: book)

        XCTAssertEqual(defaults.voiceID, "voice.one")
        XCTAssertEqual(defaults.wordsPerMinute, 310)
        XCTAssertEqual(defaults.pitch, 1.3)
        XCTAssertNil(defaults.audioSpeed, "a text book's speed is words a minute, never an audio multiple")
        XCTAssertFalse(defaults.isEmpty)
    }

    /// An audiobook's own speed, snapped as every audio speed is, is the
    /// only thing saving copies: its multiple never becomes words a minute,
    /// and a voice or pitch left in its record is not copied.
    func testAnAudiobooksSpeedIsTheOnlyThingCopied() {
        let book = Book(
            title: "Radio Hour", format: .audio, filePath: "/tmp/hour.m4b", md5Hash: UUID().uuidString,
            localVoiceID: "voice.stale", localWPM: 1.2345, localPitch: 1.7
        )
        let defaults = BookGlobalDefaults(of: book)

        XCTAssertEqual(defaults.audioSpeed, 1.25, "the speed is snapped to the grid")
        XCTAssertNil(defaults.voiceID)
        XCTAssertNil(defaults.wordsPerMinute)
        XCTAssertNil(defaults.pitch)
        XCTAssertFalse(defaults.isEmpty)
    }

    /// A book of either kind with nothing of its own has nothing to save.
    func testABookWithNothingOfItsOwnCopiesNothing() {
        for format in [BookFormat.txt, BookFormat.audio] {
            let book = Book(title: "Plain", format: format, filePath: "/tmp/plain", md5Hash: UUID().uuidString)
            XCTAssertTrue(BookGlobalDefaults(of: book).isEmpty, "\(format)")
        }
    }

    /// Applying an audiobook's defaults moves the global audio speed alone;
    /// applying a text book's moves the voice settings alone.
    func testEachKindMovesOnlyItsOwnGlobalSettings() throws {
        let settings = try makeIsolatedSettings("fr71-rule")
        let wordsBefore = settings.wordsPerMinute
        let audio = Book(title: "A", format: .audio, filePath: "/tmp/a", md5Hash: UUID().uuidString, localWPM: 1.4)

        BookGlobalDefaults(of: audio).apply(to: settings)

        XCTAssertEqual(settings.defaultAudioSpeed, 1.4)
        XCTAssertEqual(settings.wordsPerMinute, wordsBefore, "an audio multiple was not taken for words a minute")

        let text = Book(title: "T", format: .txt, filePath: "/tmp/t", md5Hash: UUID().uuidString, localWPM: 275)
        BookGlobalDefaults(of: text).apply(to: settings)

        XCTAssertEqual(settings.wordsPerMinute, 275)
        XCTAssertEqual(settings.defaultAudioSpeed, 1.4, "a text book's speed left the audio default alone")
    }

    /// The setting keeps to the player's range and grid.
    func testTheGlobalAudioSpeedIsClampedAndSnapped() throws {
        let settings = try makeIsolatedSettings("fr71-range")
        XCTAssertEqual(settings.defaultAudioSpeed, 1, "the default is the normal speed")
        settings.defaultAudioSpeed = 9
        XCTAssertEqual(settings.defaultAudioSpeed, 4)
        settings.defaultAudioSpeed = 0.01
        XCTAssertEqual(settings.defaultAudioSpeed, 0.25)
        settings.defaultAudioSpeed = 1.2345
        XCTAssertEqual(settings.defaultAudioSpeed, 1.25)
        settings.defaultAudioSpeed = .nan
        XCTAssertEqual(settings.defaultAudioSpeed, 1, "a number with no magnitude is the normal speed")
    }

    /// config.json's field is never trusted: a file from before it reads as
    /// the normal speed, and a speed off the player's grid or past its range
    /// is snapped or clamped as it is applied, so the file is written back
    /// with the speed that plays.
    func testConfigJSONsAudioSpeedIsReadSafely() throws {
        let older = try ConfigService.decode(Data(#"{"wordsPerMinute": 0, "confirmBeforeDelete": false}"#.utf8))
        XCTAssertEqual(older.defaultAudioSpeed, 1, "a file without the field is at the normal speed")

        let settings = try makeIsolatedSettings("fr71-config")
        var config = ConfigService.AppConfig()
        config.defaultAudioSpeed = 1.37
        settings.applyConfigChanges(config)
        XCTAssertEqual(settings.defaultAudioSpeed, 1.35, "an off-grid speed is snapped")

        config.defaultAudioSpeed = 9
        settings.applyConfigChanges(config)
        XCTAssertEqual(settings.defaultAudioSpeed, 4, "a speed past the range is clamped")
    }

    // MARK: - The reader

    /// Save to Global Settings on an audiobook makes its speed the global
    /// one, says which speed that is, and moves no text setting.
    func testSavingAnAudiobookSetsTheGlobalAudioSpeed() throws {
        let settings = try makeIsolatedSettings("fr71-save")
        let reader = makeAudioReader(settings: settings, localWPM: 1.35)
        defer { reader.close() }
        let wordsBefore = settings.wordsPerMinute
        XCTAssertTrue(reader.canSaveSettingsToGlobal)

        let heard = recordingAnnouncements { reader.saveSettingsToGlobal() }

        XCTAssertEqual(settings.defaultAudioSpeed, 1.35)
        XCTAssertEqual(settings.wordsPerMinute, wordsBefore)
        XCTAssertEqual(heard.announcements.map(\.message), ["Default audio speed: 1.35 times speed"])
        XCTAssertEqual(reader.book.localWPM, 1.35, "the book keeps its own speed, as a text book keeps its own")
    }

    /// Save on an audiobook with no speed of its own (the sheets offer it
    /// as they do a text book's) changes nothing and claims nothing: it says
    /// the global speed the book already plays at.
    func testSavingAnAudiobookWithNoSpeedOfItsOwnSaysTheSpeedItFollows() throws {
        let settings = try makeIsolatedSettings("fr71-save-none")
        settings.defaultAudioSpeed = 1.5
        let reader = makeAudioReader(settings: settings, localWPM: nil)
        defer { reader.close() }

        let heard = recordingAnnouncements { reader.saveSettingsToGlobal() }

        XCTAssertEqual(settings.defaultAudioSpeed, 1.5)
        XCTAssertNil(reader.book.localWPM)
        XCTAssertEqual(heard.announcements.map(\.message), ["Default audio speed: 1.5 times speed"])
    }

    /// Whether the command has anything to copy follows the book's own
    /// settings, for both kinds.
    func testTheCommandIsOfferedOnlyForABookWithSettingsOfItsOwn() throws {
        let settings = try makeIsolatedSettings("fr71-offer")
        let withSpeed = makeAudioReader(settings: settings, localWPM: 1.1)
        let without = makeAudioReader(settings: settings, localWPM: nil)
        defer { withSpeed.close(); without.close() }

        XCTAssertTrue(withSpeed.canSaveSettingsToGlobal)
        XCTAssertFalse(without.canSaveSettingsToGlobal)
    }

    /// An audiobook with no speed of its own opens at the global one, and
    /// one with a speed of its own keeps it.
    func testAudiobooksFollowTheGlobalSpeedUnlessTheyKeepTheirOwn() throws {
        let settings = try makeIsolatedSettings("fr71-follow")
        settings.defaultAudioSpeed = 1.5
        let following = makeAudioReader(settings: settings, localWPM: nil)
        let own = makeAudioReader(settings: settings, localWPM: 0.8)
        defer { following.close(); own.close() }

        XCTAssertEqual(following.audioSpeed, 1.5)
        XCTAssertEqual(own.audioSpeed, 0.8)
    }

    /// An open audiobook with no speed of its own takes a new global speed
    /// at once, its player too, as an open text book takes a new global
    /// speed: a Save in another window, or an edit of config.json, reaches
    /// it. One with a speed of its own keeps it, and neither is given one.
    func testOpenAudiobooksFollowANewGlobalSpeedAtOnce() throws {
        let center = NotificationCenter()
        let settings = try makeIsolatedSettings("fr71-live", notificationCenter: center)
        let following = makeAudioReader(settings: settings, localWPM: nil, notificationCenter: center)
        let own = makeAudioReader(settings: settings, localWPM: 0.8, notificationCenter: center)
        defer { following.close(); own.close() }
        XCTAssertEqual(following.audioSpeed, 1)

        settings.defaultAudioSpeed = 1.5

        XCTAssertEqual(following.audioSpeed, 1.5)
        XCTAssertEqual(following.audioPlaybackService.playbackSpeed, 1.5, "the player plays at the new speed")
        XCTAssertNil(following.book.localWPM, "following the global speed gives the book none of its own")
        XCTAssertEqual(own.audioSpeed, 0.8)
        XCTAssertEqual(own.book.localWPM, 0.8)
    }

    /// The Reset button sets an audiobook back to the global speed, which is
    /// the normal one until another is saved, and says which.
    func testResettingAnAudiobookGoesToTheGlobalSpeed() throws {
        let settings = try makeIsolatedSettings("fr71-reset")
        settings.defaultAudioSpeed = 1.5
        let reader = makeAudioReader(settings: settings, localWPM: 0.8)
        defer { reader.close() }

        let heard = recordingAnnouncements { reader.resetToGlobalSettings() }

        XCTAssertEqual(reader.audioSpeed, 1.5)
        XCTAssertNil(reader.book.localWPM)
        XCTAssertEqual(heard.announcements.map(\.message), ["Audio speed reset to 1.5 times speed"])

        settings.defaultAudioSpeed = 1
        let normal = makeAudioReader(settings: settings, localWPM: 0.8)
        defer { normal.close() }
        normal.resetToGlobalSettings()
        XCTAssertEqual(normal.audioSpeed, 1)
    }

    /// A text book is saved as before.
    func testSavingATextBookStillCopiesItsThreeSettings() throws {
        let settings = try makeIsolatedSettings("fr71-text")
        let book = Book(
            title: "Text", format: .txt, filePath: "/tmp/\(UUID().uuidString).txt", md5Hash: UUID().uuidString,
            localWPM: 310, localPitch: 1.3
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        let reader = ReaderViewModel(book: book, libraryViewModel: library, settingsViewModel: settings)
        defer { reader.close() }
        XCTAssertTrue(reader.canSaveSettingsToGlobal)

        recordingAnnouncements { reader.saveSettingsToGlobal() }

        XCTAssertEqual(settings.wordsPerMinute, 310)
        XCTAssertEqual(settings.pitchMultiplier, 1.3, accuracy: 0.001)
        XCTAssertEqual(settings.defaultAudioSpeed, 1)
    }

    // MARK: - The words

    /// An audiobook's save command names the one setting it copies; a text
    /// book's words are the ones every release has used.
    func testTheSaveCommandsWordsNameWhatTheBookKind() {
        XCTAssertEqual(
            BookSettingsWording.saveLabel(isAudioBook: true),
            "Save this book's audio speed as the global default"
        )
        XCTAssertEqual(
            BookSettingsWording.saveHint(isAudioBook: true),
            "Updates the default audio speed for every audiobook without a speed of its own."
        )
        XCTAssertEqual(BookSettingsWording.saveLabel(isAudioBook: false), BookSettingsWording.saveAsDefaultsLabel)
        XCTAssertEqual(BookSettingsWording.saveHint(isAudioBook: false), BookSettingsWording.saveAsDefaultsHint)
    }

    /// An audiobook's Reset names the speed it goes to: the normal one in
    /// the words of earlier releases, another one as the global settings.
    func testAnAudiobooksResetNamesTheSpeedItGoesTo() {
        XCTAssertEqual(BookSettingsWording.resetButtonTitle(isAudioBook: true, audioDefault: 1), "Reset to Normal Speed")
        XCTAssertEqual(BookSettingsWording.resetLabel(isAudioBook: true, audioDefault: 1), "Reset to normal audio speed")
        XCTAssertEqual(BookSettingsWording.resetHint(isAudioBook: true, audioDefault: 1), "Resets this book to 1.0 times speed")

        XCTAssertEqual(BookSettingsWording.resetButtonTitle(isAudioBook: true, audioDefault: 1.5), "Reset to Global Settings")
        XCTAssertEqual(
            BookSettingsWording.resetLabel(isAudioBook: true, audioDefault: 1.5),
            "Reset this book's audio speed to the global default"
        )
        XCTAssertEqual(BookSettingsWording.resetHint(isAudioBook: true, audioDefault: 1.5), "Resets this book to 1.5 times speed")

        // A text book's reset never depends on the audio speed.
        XCTAssertEqual(BookSettingsWording.resetButtonTitle(isAudioBook: false, audioDefault: 1.5), "Reset to Global Settings")
        XCTAssertEqual(BookSettingsWording.resetLabel(isAudioBook: false, audioDefault: 1.5), BookSettingsWording.resetToDefaultsLabel)
    }

    // MARK: - The Mac's sheet, as VoiceOver reads it

    /// The audiobook's sheet has the Save button: VoiceOver finds it, reads
    /// its label and hint, and a press makes the book's speed the global
    /// one.
    func testTheAudiobookSheetsSaveButtonIsReadAndPressedAsVoiceOverDoes() throws {
        let settings = try makeIsolatedSettings("fr71-sheet")
        let reader = makeAudioReader(settings: settings, localWPM: 1.35)
        defer { reader.close() }
        let label = BookSettingsWording.saveLabel(isAudioBook: true)

        try withHostedView(BookVoicePickerView(viewModel: reader), until: { !self.clientControls(in: $0).isEmpty }) { hosting in
            XCTAssertTrue(
                waitUntil(timeout: 10) { self.clientControls(in: hosting).contains { $0.label == label } },
                "no control is named \(label): \(self.clientControls(in: hosting).map(\.summary))"
            )
            let button = try XCTUnwrap(clientControls(in: hosting).first { $0.label == label })
            XCTAssertEqual(button.role, "AXButton")
            XCTAssertTrue(button.isEnabled)
            XCTAssertEqual(button.text(kAXHelpAttribute), BookSettingsWording.saveHint(isAudioBook: true))

            XCTAssertTrue(button.perform(kAXPressAction), "the press was refused")
            XCTAssertTrue(waitUntil { settings.defaultAudioSpeed == 1.35 }, "the press did not save the speed")
        }
    }

    // MARK: - Helpers

    /// A reader of an audiobook with `localWPM` as its own speed, on
    /// `settings`, listening on `notificationCenter` (the app's unless the
    /// test's settings post to a center of its own that the reader hears).
    private func makeAudioReader(
        settings: SettingsViewModel,
        localWPM: Double?,
        notificationCenter: NotificationCenter = .default
    ) -> ReaderViewModel {
        let book = Book(
            title: "Radio Hour",
            format: .audio,
            filePath: "/tmp/\(UUID().uuidString).wav",
            md5Hash: UUID().uuidString,
            localWPM: localWPM
        )
        let library = LibraryViewModel(initializeServices: false)
        library.library = Library(books: [book])
        return ReaderViewModel(
            book: book,
            libraryViewModel: library,
            settingsViewModel: settings,
            notificationCenter: notificationCenter
        )
    }
}
