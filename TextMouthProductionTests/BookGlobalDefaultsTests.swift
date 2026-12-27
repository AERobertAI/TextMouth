import AppKit
import ApplicationServices
import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthParsers

/// Save to Global Settings for an audiobook's speed (FR71) and pitch (FR81):
/// the one rule for both kinds of book (`BookGlobalDefaults`), the global
/// audio speed and pitch it writes, the audiobooks that follow them, the
/// Reset button that goes back to them, and the control on the Mac's sheet
/// as VoiceOver reads and presses it.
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

    /// An audiobook's own speed and pitch (FR81), snapped as every audio
    /// speed and pitch is, are the only things saving copies: its multiples
    /// never become words a minute or the voice's pitch, and a voice left in
    /// its record is not copied.
    func testAnAudiobooksSpeedAndPitchAreTheOnlyThingsCopied() {
        let book = Book(
            title: "Radio Hour", format: .audio, filePath: "/tmp/hour.m4b", md5Hash: UUID().uuidString,
            localVoiceID: "voice.stale", localWPM: 1.2345, localPitch: 1.71
        )
        let defaults = BookGlobalDefaults(of: book)

        XCTAssertEqual(defaults.audioSpeed, 1.25, "the speed is snapped to the grid")
        XCTAssertEqual(defaults.audioPitch, 1.7, "the pitch is snapped to the same grid")
        XCTAssertNil(defaults.voiceID)
        XCTAssertNil(defaults.wordsPerMinute)
        XCTAssertNil(defaults.pitch, "an audiobook's pitch is never the voice's")
        XCTAssertFalse(defaults.isEmpty)

        // A pitch alone is something to save.
        let pitchOnly = Book(
            title: "Radio Hour", format: .audio, filePath: "/tmp/hour.m4b", md5Hash: UUID().uuidString, localPitch: 0.8
        )
        XCTAssertEqual(BookGlobalDefaults(of: pitchOnly).audioPitch, 0.8)
        XCTAssertNil(BookGlobalDefaults(of: pitchOnly).audioSpeed)
        XCTAssertFalse(BookGlobalDefaults(of: pitchOnly).isEmpty)
    }

    /// A book of either kind with nothing of its own has nothing to save.
    func testABookWithNothingOfItsOwnCopiesNothing() {
        for format in [BookFormat.txt, BookFormat.audio] {
            let book = Book(title: "Plain", format: format, filePath: "/tmp/plain", md5Hash: UUID().uuidString)
            XCTAssertTrue(BookGlobalDefaults(of: book).isEmpty, "\(format)")
        }
    }

    /// Applying an audiobook's defaults moves the global audio speed and
    /// pitch alone; applying a text book's moves the voice settings alone.
    func testEachKindMovesOnlyItsOwnGlobalSettings() throws {
        let settings = try makeIsolatedSettings("fr71-rule")
        let wordsBefore = settings.wordsPerMinute
        let pitchBefore = settings.pitchMultiplier
        let audio = Book(
            title: "A", format: .audio, filePath: "/tmp/a", md5Hash: UUID().uuidString, localWPM: 1.4, localPitch: 1.2
        )

        BookGlobalDefaults(of: audio).apply(to: settings)

        XCTAssertEqual(settings.defaultAudioSpeed, 1.4)
        XCTAssertEqual(settings.defaultAudioPitch, 1.2)
        XCTAssertEqual(settings.wordsPerMinute, wordsBefore, "an audio multiple was not taken for words a minute")
        XCTAssertEqual(settings.pitchMultiplier, pitchBefore, "an audio pitch was not taken for the voice's")

        let text = Book(
            title: "T", format: .txt, filePath: "/tmp/t", md5Hash: UUID().uuidString, localWPM: 275, localPitch: 1.6
        )
        BookGlobalDefaults(of: text).apply(to: settings)

        XCTAssertEqual(settings.wordsPerMinute, 275)
        XCTAssertEqual(settings.pitchMultiplier, 1.6, accuracy: 0.001)
        XCTAssertEqual(settings.defaultAudioSpeed, 1.4, "a text book's speed left the audio default alone")
        XCTAssertEqual(settings.defaultAudioPitch, 1.2, "a text book's pitch left the audio default alone")
    }

    /// The setting keeps to the player's range and grid; a speed of 0 or
    /// below means nothing as a multiple, so it is the normal speed rather
    /// than the slowest (FU34).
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
        for nothing in [0.0, -1.5] {
            settings.defaultAudioSpeed = 2
            settings.defaultAudioSpeed = nothing
            XCTAssertEqual(settings.defaultAudioSpeed, 1, "a speed of \(nothing) is the normal speed")
        }
    }

    /// The global audio pitch (FR81) keeps to the voice's range, on the
    /// speed's grid; a pitch of 0 or below, or with no magnitude, is the
    /// normal one.
    func testTheGlobalAudioPitchIsClampedAndSnapped() throws {
        let settings = try makeIsolatedSettings("fr81-range")
        XCTAssertEqual(settings.defaultAudioPitch, 1, "the default is the recording's own pitch")
        settings.defaultAudioPitch = 9
        XCTAssertEqual(settings.defaultAudioPitch, 2)
        settings.defaultAudioPitch = 0.01
        XCTAssertEqual(settings.defaultAudioPitch, 0.5)
        settings.defaultAudioPitch = 1.2345
        XCTAssertEqual(settings.defaultAudioPitch, 1.25)
        for nothing in [0.0, -1.5, .nan, .infinity] {
            settings.defaultAudioPitch = 1.5
            settings.defaultAudioPitch = nothing
            XCTAssertEqual(settings.defaultAudioPitch, 1, "a pitch of \(nothing) is the normal pitch")
        }
    }

    /// config.json's fields are never trusted: a file from before them reads
    /// as the normal speed and pitch, a value off the player's grid or past
    /// its range is snapped or clamped as it is applied, so the file is
    /// written back with what plays, and one of 0 or below is the normal
    /// one, not the lowest (FU34).
    func testConfigJSONsAudioSpeedAndPitchAreReadSafely() throws {
        let older = try ConfigService.decode(Data(#"{"wordsPerMinute": 0, "confirmBeforeDelete": false}"#.utf8))
        XCTAssertEqual(older.defaultAudioSpeed, 1, "a file without the field is at the normal speed")
        XCTAssertEqual(older.defaultAudioPitch, 1, "a file without the field is at the normal pitch")

        let settings = try makeIsolatedSettings("fr71-config")
        var config = ConfigService.AppConfig()
        config.defaultAudioSpeed = 1.37
        config.defaultAudioPitch = 1.12
        settings.applyConfigChanges(config)
        XCTAssertEqual(settings.defaultAudioSpeed, 1.35, "an off-grid speed is snapped")
        XCTAssertEqual(settings.defaultAudioPitch, 1.1, "an off-grid pitch is snapped")

        config.defaultAudioSpeed = 9
        config.defaultAudioPitch = 9
        settings.applyConfigChanges(config)
        XCTAssertEqual(settings.defaultAudioSpeed, 4, "a speed past the range is clamped")
        XCTAssertEqual(settings.defaultAudioPitch, 2, "a pitch past the range is clamped")

        for nothing in [0.0, -2.0] {
            let decoded = try ConfigService.decode(Data(#"{"defaultAudioSpeed": \#(nothing), "defaultAudioPitch": \#(nothing)}"#.utf8))
            XCTAssertEqual(decoded.defaultAudioSpeed, 1, "a speed of \(nothing) in the file is the normal speed")
            XCTAssertEqual(decoded.defaultAudioPitch, 1, "a pitch of \(nothing) in the file is the normal pitch")
            config.defaultAudioSpeed = nothing
            config.defaultAudioPitch = nothing
            settings.applyConfigChanges(config)
            XCTAssertEqual(settings.defaultAudioSpeed, 1, "a speed of \(nothing) applied is the normal speed")
            XCTAssertEqual(settings.defaultAudioPitch, 1, "a pitch of \(nothing) applied is the normal pitch")
        }
    }

    // MARK: - The reader

    /// Save to Global Settings on an audiobook makes its speed and pitch the
    /// global ones, says which they are, and moves no text setting.
    func testSavingAnAudiobookSetsTheGlobalAudioSpeedAndPitch() throws {
        let settings = try makeIsolatedSettings("fr71-save")
        let reader = makeAudioReader(settings: settings, localWPM: 1.35, localPitch: 0.75)
        defer { reader.close() }
        let wordsBefore = settings.wordsPerMinute
        let pitchBefore = settings.pitchMultiplier
        XCTAssertTrue(reader.canSaveSettingsToGlobal)

        let heard = recordingAnnouncements { reader.saveSettingsToGlobal() }

        XCTAssertEqual(settings.defaultAudioSpeed, 1.35)
        XCTAssertEqual(settings.defaultAudioPitch, 0.75)
        XCTAssertEqual(settings.wordsPerMinute, wordsBefore)
        XCTAssertEqual(settings.pitchMultiplier, pitchBefore)
        XCTAssertEqual(heard.announcements.map(\.message), ["Default audio settings: 1.35 times speed, 0.75 times pitch"])
        XCTAssertEqual(reader.book.localWPM, 1.35, "the book keeps its own speed, as a text book keeps its own")
        XCTAssertEqual(reader.book.localPitch, 0.75, "and its own pitch")
    }

    /// Save on an audiobook with no speed or pitch of its own (the sheets
    /// offer it as they do a text book's) changes nothing and claims
    /// nothing: it says the global speed and pitch the book already plays at.
    func testSavingAnAudiobookWithNoSettingsOfItsOwnSaysTheOnesItFollows() throws {
        let settings = try makeIsolatedSettings("fr71-save-none")
        settings.defaultAudioSpeed = 1.5
        settings.defaultAudioPitch = 1.25
        let reader = makeAudioReader(settings: settings, localWPM: nil)
        defer { reader.close() }

        let heard = recordingAnnouncements { reader.saveSettingsToGlobal() }

        XCTAssertEqual(settings.defaultAudioSpeed, 1.5)
        XCTAssertEqual(settings.defaultAudioPitch, 1.25)
        XCTAssertNil(reader.book.localWPM)
        XCTAssertNil(reader.book.localPitch)
        XCTAssertEqual(heard.announcements.map(\.message), ["Default audio settings: 1.5 times speed, 1.25 times pitch"])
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

    /// An audiobook with no pitch of its own opens at the global one, its
    /// player too, and one with a pitch of its own keeps it (FR81); a pitch
    /// alone is a setting of its own to save.
    func testAudiobooksFollowTheGlobalPitchUnlessTheyKeepTheirOwn() throws {
        let settings = try makeIsolatedSettings("fr81-follow")
        settings.defaultAudioPitch = 1.25
        let following = makeAudioReader(settings: settings, localWPM: nil)
        let own = makeAudioReader(settings: settings, localWPM: nil, localPitch: 0.8)
        defer { following.close(); own.close() }

        XCTAssertEqual(following.audioPitch, 1.25)
        XCTAssertEqual(following.audioPlaybackService.pitch, 1.25, "the player shifts what it loads")
        XCTAssertEqual(own.audioPitch, 0.8)
        XCTAssertEqual(own.audioPlaybackService.pitch, 0.8)
        XCTAssertTrue(own.canSaveSettingsToGlobal)
        XCTAssertFalse(following.canSaveSettingsToGlobal)
    }

    /// The Audio pitch slider's one write path (FR81): the pitch is snapped
    /// and clamped, given to the player, kept as the book's own in its
    /// record, and said as the slider says it; a text book's voice pitch is
    /// never written through it.
    func testSettingAnAudiobooksPitchAppliesSavesAndSaysIt() throws {
        let settings = try makeIsolatedSettings("fr81-set")
        let reader = makeAudioReader(settings: settings, localWPM: nil)
        defer { reader.close() }

        let heard = recordingAnnouncements { reader.setAudioPitch(1.33) }

        XCTAssertEqual(reader.audioPitch, 1.35)
        XCTAssertEqual(reader.audioPlaybackService.pitch, 1.35)
        XCTAssertEqual(reader.book.localPitch, 1.35)
        XCTAssertEqual(reader.libraryViewModel.library.books.first?.localPitch, 1.35, "the library keeps it")
        XCTAssertEqual(heard.announcements.map(\.message), ["1.35 times pitch"])
        recordingAnnouncements { reader.setAudioPitch(7) }
        XCTAssertEqual(reader.audioPitch, 2, "a pitch past the voice's range is clamped")

        let text = makeTextReader(settings: settings)
        defer { text.close() }
        recordingAnnouncements { text.setAudioPitch(1.5) }
        XCTAssertNil(text.book.localPitch, "a text book's pitch is its voice's")
    }

    /// An audiobook's pitch is its audio's alone: the speech that answers
    /// Where Am I? in its reader keeps the voice's pitch (FR81), as its
    /// speed keeps the voice's speed (FR71).
    func testAnAudiobooksPitchNeverReachesTheVoice() throws {
        let settings = try makeIsolatedSettings("fr81-voice")
        let reader = makeAudioReader(settings: settings, localWPM: 1.5, localPitch: 1.8)
        defer { reader.close() }
        // The voice's pitch as the reader opened, whatever the preferences
        // gave it: opening the audiobook left the book's pitch out of it.
        let voicePitch = reader.speechService.pitchMultiplier
        XCTAssertNotEqual(voicePitch, 1.8, accuracy: 0.001, "opening the audiobook gave the voice its audio's pitch")

        reader.applyLocalSpeechOverrides()

        XCTAssertEqual(reader.speechService.pitchMultiplier, voicePitch, accuracy: 0.001, "the voice keeps its own pitch")
        XCTAssertEqual(reader.audioPitch, 1.8, "the audio keeps the book's")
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

    /// An open audiobook with no pitch of its own takes a new global pitch at
    /// once, its player too (FR81); one with a pitch of its own keeps it.
    func testOpenAudiobooksFollowANewGlobalPitchAtOnce() throws {
        let center = NotificationCenter()
        let settings = try makeIsolatedSettings("fr81-live", notificationCenter: center)
        let following = makeAudioReader(settings: settings, localWPM: nil, notificationCenter: center)
        let own = makeAudioReader(settings: settings, localWPM: nil, localPitch: 0.8, notificationCenter: center)
        defer { following.close(); own.close() }
        XCTAssertEqual(following.audioPitch, 1)
        XCTAssertEqual(following.audioPlaybackService.pitch, 1)

        settings.defaultAudioPitch = 1.5

        XCTAssertEqual(following.audioPitch, 1.5)
        XCTAssertEqual(following.audioPlaybackService.pitch, 1.5, "the player shifts by the new pitch")
        XCTAssertNil(following.book.localPitch, "following the global pitch gives the book none of its own")
        XCTAssertEqual(own.audioPitch, 0.8)
        XCTAssertEqual(own.audioPlaybackService.pitch, 0.8)
    }

    /// The Reset button sets an audiobook back to the global speed and
    /// pitch, the normal ones until others are saved, and says which.
    func testResettingAnAudiobookGoesToTheGlobalSpeedAndPitch() throws {
        let settings = try makeIsolatedSettings("fr71-reset")
        settings.defaultAudioSpeed = 1.5
        let reader = makeAudioReader(settings: settings, localWPM: 0.8, localPitch: 1.6)
        defer { reader.close() }

        let heard = recordingAnnouncements { reader.resetToGlobalSettings() }

        XCTAssertEqual(reader.audioSpeed, 1.5)
        XCTAssertEqual(reader.audioPitch, 1)
        XCTAssertEqual(reader.audioPlaybackService.pitch, 1, "the player no longer shifts the audio")
        XCTAssertNil(reader.book.localWPM)
        XCTAssertNil(reader.book.localPitch)
        XCTAssertEqual(heard.announcements.map(\.message), ["Audio settings reset to 1.5 times speed, 1.0 times pitch"])

        settings.defaultAudioSpeed = 1
        settings.defaultAudioPitch = 0.9
        let normal = makeAudioReader(settings: settings, localWPM: 0.8, localPitch: 1.6)
        defer { normal.close() }
        recordingAnnouncements { normal.resetToGlobalSettings() }
        XCTAssertEqual(normal.audioSpeed, 1)
        XCTAssertEqual(normal.audioPitch, 0.9)
    }

    /// A change of the global audio speed or pitch announces a change of
    /// every open audiobook's reader, even one that keeps its own of both,
    /// so its sheet names the new defaults in its Reset button (FU34); a
    /// text book's reader is left alone.
    func testANewGlobalAudioSettingRefreshesAnOpenAudiobooksSheet() throws {
        let center = NotificationCenter()
        let settings = try makeIsolatedSettings("fu34-sheet", notificationCenter: center)
        let own = makeAudioReader(settings: settings, localWPM: 0.8, localPitch: 1.2, notificationCenter: center)
        defer { own.close() }
        let snapshot = ReaderSnapshot(of: own) { $0.settingsViewModel.defaultAudioSpeed }
        var announced = 0
        let subscription = own.objectWillChange.sink { _ in announced += 1 }
        defer { subscription.cancel() }

        settings.defaultAudioSpeed = 1.5

        XCTAssertGreaterThan(announced, 0, "the reader announced no change")
        XCTAssertTrue(waitUntil { snapshot.value == 1.5 }, "the sheet's snapshot kept \(snapshot.value)")
        XCTAssertEqual(own.audioSpeed, 0.8, "the book keeps its own speed")
    }

    /// A text book is saved as before, its pitch the voice's, never the
    /// audio's.
    func testSavingATextBookStillCopiesItsThreeSettings() throws {
        let settings = try makeIsolatedSettings("fr71-text")
        let reader = makeTextReader(settings: settings, localWPM: 310, localPitch: 1.3)
        defer { reader.close() }
        XCTAssertTrue(reader.canSaveSettingsToGlobal)

        recordingAnnouncements { reader.saveSettingsToGlobal() }

        XCTAssertEqual(settings.wordsPerMinute, 310)
        XCTAssertEqual(settings.pitchMultiplier, 1.3, accuracy: 0.001)
        XCTAssertEqual(settings.defaultAudioSpeed, 1)
        XCTAssertEqual(settings.defaultAudioPitch, 1)
    }

    // MARK: - The words

    /// An audiobook's save command names the two settings it copies (FR81);
    /// a text book's words are the ones every release has used.
    func testTheSaveCommandsWordsNameWhatTheBookKind() {
        XCTAssertEqual(
            BookSettingsWording.saveLabel(isAudioBook: true),
            "Save this book's audio speed and pitch as the global defaults"
        )
        XCTAssertEqual(
            BookSettingsWording.saveHint(isAudioBook: true),
            "Updates the default audio speed and pitch for every audiobook without settings of its own."
        )
        XCTAssertEqual(BookSettingsWording.saveLabel(isAudioBook: false), BookSettingsWording.saveAsDefaultsLabel)
        XCTAssertEqual(BookSettingsWording.saveHint(isAudioBook: false), BookSettingsWording.saveAsDefaultsHint)
    }

    /// An audiobook's Reset names the speed and pitch it goes to: the normal
    /// ones by that name, others as the global settings, once either is not
    /// normal.
    func testAnAudiobooksResetNamesTheSpeedAndPitchItGoesTo() {
        XCTAssertEqual(
            BookSettingsWording.resetButtonTitle(isAudioBook: true, audioDefault: 1, pitchDefault: 1),
            "Reset to Normal Speed and Pitch"
        )
        XCTAssertEqual(
            BookSettingsWording.resetLabel(isAudioBook: true, audioDefault: 1, pitchDefault: 1),
            "Reset to normal audio speed and pitch"
        )
        XCTAssertEqual(
            BookSettingsWording.resetHint(isAudioBook: true, audioDefault: 1, pitchDefault: 1),
            "Resets this book to 1.0 times speed, 1.0 times pitch"
        )

        for (speed, pitch) in [(1.5, 1.0), (1.0, 0.75)] {
            XCTAssertEqual(
                BookSettingsWording.resetButtonTitle(isAudioBook: true, audioDefault: speed, pitchDefault: pitch),
                "Reset to Global Settings"
            )
            XCTAssertEqual(
                BookSettingsWording.resetLabel(isAudioBook: true, audioDefault: speed, pitchDefault: pitch),
                "Reset this book's audio speed and pitch to the global defaults"
            )
        }
        XCTAssertEqual(
            BookSettingsWording.resetHint(isAudioBook: true, audioDefault: 1.5, pitchDefault: 0.75),
            "Resets this book to 1.5 times speed, 0.75 times pitch"
        )

        // A text book's reset never depends on the audio speed or pitch.
        XCTAssertEqual(
            BookSettingsWording.resetButtonTitle(isAudioBook: false, audioDefault: 1, pitchDefault: 1),
            "Reset to Global Settings"
        )
        XCTAssertEqual(
            BookSettingsWording.resetLabel(isAudioBook: false, audioDefault: 1.5, pitchDefault: 1.5),
            BookSettingsWording.resetToDefaultsLabel
        )
        XCTAssertEqual(
            BookSettingsWording.resetHint(isAudioBook: false, audioDefault: 1.5, pitchDefault: 1.5),
            BookSettingsWording.resetToDefaultsHint
        )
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

        try withHostedView(ReaderBookSettingsSheet(viewModel: reader), until: { !self.clientControls(in: $0).isEmpty }) { hosting in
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

    /// A reader of an audiobook with `localWPM` as its own speed and
    /// `localPitch` as its own pitch, on `settings`, listening on
    /// `notificationCenter` (the app's unless the test's settings post to a
    /// center of its own that the reader hears).
    private func makeAudioReader(
        settings: SettingsViewModel,
        localWPM: Double?,
        localPitch: Double? = nil,
        notificationCenter: NotificationCenter = .default
    ) -> ReaderViewModel {
        makeReader(
            Book(
                title: "Radio Hour",
                format: .audio,
                filePath: "/tmp/\(UUID().uuidString).wav",
                md5Hash: UUID().uuidString,
                localWPM: localWPM,
                localPitch: localPitch
            ),
            settings: settings,
            notificationCenter: notificationCenter
        )
    }

    /// A reader of a text book with `localWPM` and `localPitch` as its own
    /// voice's speed and pitch, on `settings`.
    private func makeTextReader(
        settings: SettingsViewModel,
        localWPM: Double? = nil,
        localPitch: Double? = nil
    ) -> ReaderViewModel {
        makeReader(
            Book(
                title: "Text", format: .txt, filePath: "/tmp/\(UUID().uuidString).txt", md5Hash: UUID().uuidString,
                localWPM: localWPM, localPitch: localPitch
            ),
            settings: settings,
            notificationCenter: .default
        )
    }

    /// A reader of `book`, the one book of a library of its own, on
    /// `settings`, listening on `notificationCenter`.
    private func makeReader(
        _ book: Book,
        settings: SettingsViewModel,
        notificationCenter: NotificationCenter
    ) -> ReaderViewModel {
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
