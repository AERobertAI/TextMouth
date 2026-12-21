import XCTest
@testable import TextMouth

/// The controls of a place's own voice, speed, and pitch as plain values
/// (FR23): what each shows, what it changes, and what becomes of the books
/// that keep settings of their own. The sheets that draw them have tests of
/// their own.
@MainActor
final class PlaybackScopeModelTests: XCTestCase {

    /// A shelf whose folder "Fiction" has the settings `scope`, and the model
    /// of that folder's controls, with the shelf's global settings and the
    /// global voice "Orla".
    private func makeModel(_ scope: PlaybackScope = PlaybackScope()) throws -> (shelf: PlaybackScopeShelf, model: PlaybackScopeModel) {
        let shelf = try PlaybackScopeShelf(self, scope: scope)
        return (shelf, model(of: shelf.place, in: shelf))
    }

    /// The model of the controls of `place`.
    private func model(of place: PlaybackPlace, in shelf: PlaybackScopeShelf) -> PlaybackScopeModel {
        let defaults = makeSandboxedPreferences("PlaybackScopeModel")
        defaults.set(180, forKey: SettingsPolicy.wordsPerMinute.key)
        defaults.set(1.2, forKey: SettingsPolicy.pitchMultiplier.key)
        defaults.set(1.2, forKey: SettingsPolicy.defaultAudioSpeed.key)
        defaults.set(0.9, forKey: SettingsPolicy.defaultAudioPitch.key)
        defaults.set("voice.orla", forKey: SpeechExportVoiceSettings.globalVoiceKey)
        let model = PlaybackScopeModel(place: place, library: shelf.library, defaults: defaults, catalog: Self.noVoices)
        model.voices = Self.voices
        return model
    }

    /// A catalog that lists nothing, so no test asks the speech service.
    private static let noVoices = VoiceCatalog(listVoices: { [] })

    /// Adds a folder inside "Fiction" with the settings `scope`.
    private func addSeries(_ scope: PlaybackScope, to shelf: PlaybackScopeShelf) -> PlaybackPlace {
        var series = BookFolder(name: "Series", parentPath: "Fiction")
        series.playbackScope = scope
        shelf.library.library.folders.append(series)
        return .folder(series.id)
    }

    // MARK: - The Switches

    /// Switching a kind on changes nothing heard: each slider stands where it
    /// played already and says where that is set, until it is moved.
    func testSwitchingOnChangesNothingUntilAValueIsSet() throws {
        let (shelf, model) = try makeModel()
        let reader = shelf.open()
        XCTAssertFalse(model.isOn(.speech))

        model.setOn(.speech, true)
        XCTAssertEqual(shelf.library.playbackScope(of: shelf.place), PlaybackScope(speech: PlaybackChoices()))
        XCTAssertEqual(model.value(of: .speed), 180)
        XCTAssertEqual(model.words(of: .speed), "180 words per minute, the global setting")
        XCTAssertEqual(model.words(of: .pitch), "1.2x, the global setting")
        XCTAssertEqual(reader.speechService.wordsPerMinute, 180)

        model.set(.speed, to: 180)
        XCTAssertNil(shelf.library.playbackScope(of: shelf.place)?.speech?.speed, "a slider that didn't move sets nothing")
        model.set(.speed, to: 300)
        XCTAssertEqual(model.words(of: .speed), "300 words per minute")
        XCTAssertEqual(reader.speechService.wordsPerMinute, 300, "an open book follows at once")
        XCTAssertEqual(reader.speechService.pitchMultiplier, 1.2, accuracy: 0.001)
    }

    /// A kind switched off loses nothing if it is switched on again before
    /// the sheet closes; the other kind is not touched.
    func testSwitchingOffAndOnAgainGivesTheSettingsBack() throws {
        let speech = PlaybackChoices(speed: 300, pitch: 0.8)
        let scope = PlaybackScope(speech: speech, audio: PlaybackChoices(speed: 2))
        let (shelf, model) = try makeModel(scope)
        model.setOn(.speech, false)
        XCTAssertEqual(shelf.library.playbackScope(of: shelf.place), PlaybackScope(audio: PlaybackChoices(speed: 2)))
        model.setOn(.speech, true)
        XCTAssertEqual(shelf.library.playbackScope(of: shelf.place), scope)

        model.setOn(.speech, false)
        let reopened = self.model(of: shelf.place, in: shelf)
        reopened.setOn(.speech, true)
        XCTAssertEqual(shelf.library.playbackScope(of: shelf.place)?.speech, PlaybackChoices(), "a new sheet starts with nothing chosen")
    }

    /// The switches offered are for what a feed's items are, and for any kind
    /// that is on already.
    func testTheSwitchesFollowWhatTheItemsAre() throws {
        XCTAssertEqual(PlaybackKind.kinds(of: .episode), [.audio])
        XCTAssertEqual(PlaybackKind.kinds(of: .article), [.speech])
        XCTAssertEqual(PlaybackKind.kinds(of: .item), [.speech, .audio])

        let (_, model) = try makeModel(PlaybackScope(speech: PlaybackChoices()))
        XCTAssertEqual(model.kinds(offering: [.audio]), [.speech, .audio])
        model.setOn(.speech, false)
        XCTAssertEqual(model.kinds(offering: [.audio]), [.audio])
    }

    // MARK: - The Values

    /// An audio slider moves on the player's steps, and says its value as a
    /// book's own sheet does.
    func testTheAudioSlidersAreThePlayers() throws {
        let (shelf, model) = try makeModel(PlaybackScope(audio: PlaybackChoices()))
        XCTAssertEqual(PlaybackScopeSlider.of(.audio), [.audioSpeed, .audioPitch])
        XCTAssertEqual(PlaybackScopeSlider.of(.speech), [.speed, .pitch])
        XCTAssertEqual(model.words(of: .audioSpeed), "1.2 times speed, the global setting")
        XCTAssertEqual(PlaybackScopeSlider.audioSpeed.step, 0.05)
        XCTAssertEqual(PlaybackScopeSlider.audioSpeed.rule.range, 0.25...4)
        XCTAssertEqual(PlaybackScopeSlider.speed.step, 25)
        XCTAssertEqual(PlaybackScopeSlider.speed.rule.range, 50...650)

        model.set(.audioSpeed, to: 1.5)
        model.set(.audioPitch, to: 1.1)
        XCTAssertEqual(model.words(of: .audioSpeed), "1.5 times speed")
        XCTAssertEqual(model.words(of: .audioPitch), "1.1 times pitch")
        XCTAssertEqual(shelf.library.playbackScope(of: shelf.place), PlaybackScope(audio: PlaybackChoices(speed: 1.5, pitch: 1.1)))
    }

    /// A folder inside another shows what that one sets, by its name, for
    /// each value it has not set itself.
    func testAValueSetFurtherOutNamesItsPlace() throws {
        let shelf = try PlaybackScopeShelf(self, scope: PlaybackScope(speech: PlaybackChoices(speed: 300)))
        let series = model(of: addSeries(PlaybackScope(speech: PlaybackChoices()), to: shelf), in: shelf)
        XCTAssertEqual(series.words(of: .speed), "300 words per minute, set for the folder Fiction")
        XCTAssertEqual(series.words(of: .pitch), "1.2x, the global setting")
        series.set(.speed, to: 325)
        XCTAssertEqual(series.words(of: .speed), "325 words per minute")
        XCTAssertEqual(shelf.library.playbackScope(of: shelf.place)?.speech?.speed, 300, "the outer folder keeps its own")
    }

    /// A global setting changed while the sheet is open shows at once.
    func testTheGlobalSettingsAreFollowed() async throws {
        let shelf = try PlaybackScopeShelf(self, scope: PlaybackScope(speech: PlaybackChoices()))
        let defaults = makeSandboxedPreferences("PlaybackScopeModelGlobals")
        let model = PlaybackScopeModel(
            place: shelf.place, library: shelf.library, defaults: defaults, catalog: Self.noVoices
        )
        XCTAssertEqual(model.words(of: .speed), "200 words per minute, the global setting")
        defaults.set(250, forKey: SettingsPolicy.wordsPerMinute.key)
        await drainMainQueue()
        XCTAssertEqual(model.words(of: .speed), "250 words per minute, the global setting")
    }

    // MARK: - The Voice

    /// Three voices, as plain values, so the test needs none installed.
    private static let voices = [
        PhoneVoiceOption(identifier: "voice.nils", name: "Nils", qualityLabel: "Standard", language: "de-DE", isPersonalVoice: false),
        PhoneVoiceOption(identifier: "voice.orla", name: "Orla", qualityLabel: "Enhanced", language: "en-IE", isPersonalVoice: false),
        PhoneVoiceOption(identifier: "voice.tamsin", name: "Tamsin", qualityLabel: "Premium", language: "en-GB", isPersonalVoice: false)
    ]

    /// The first choice is no voice of the place's own and names the one that
    /// reads then; the others are the voices of the language chosen.
    func testTheVoiceChoicesStartWithTheGlobalVoice() throws {
        let (shelf, model) = try makeModel(PlaybackScope(speech: PlaybackChoices()))
        XCTAssertEqual(model.language, "en", "the global voice's")
        XCTAssertEqual(model.languageChoices.map(\.id), ["", "de", "en"])
        XCTAssertEqual(
            model.voiceChoices.map(\.label),
            ["Use the global setting (Orla)", "Orla, Enhanced quality", "Tamsin, Premium quality"]
        )

        model.voiceID = "voice.nils"
        XCTAssertEqual(shelf.library.playbackScope(of: shelf.place)?.speech?.voiceID, "voice.nils")
        XCTAssertEqual(model.language, "de", "until the listener chooses one, that of the voice that reads")
        model.language = "en"
        XCTAssertEqual(
            model.voiceChoices.map(\.id), [nil, "voice.nils", "voice.orla", "voice.tamsin"],
            "the voice chosen is offered whatever the language"
        )
        model.language = ""
        XCTAssertEqual(model.voiceChoices.count, 4, "every voice")
        model.voiceID = nil
        XCTAssertNil(shelf.library.playbackScope(of: shelf.place)?.speech?.voiceID)
    }

    /// A voice this device lacks is still shown as the one chosen, and the
    /// first choice says when it can't name the voice that reads.
    func testAVoiceThatIsNotInstalledIsStillTheChoice() throws {
        let (_, model) = try makeModel(PlaybackScope(speech: PlaybackChoices(voiceID: "voice.elsewhere")))
        model.voices = [Self.voices[0]]
        XCTAssertEqual(model.language, "", "no voice that reads is known, so every language")
        XCTAssertEqual(model.voiceChoices.map(\.id), [nil, "voice.elsewhere", "voice.nils"])
        XCTAssertEqual(model.voiceChoices.map(\.label), [
            "Use the global setting (the system's default voice)", "A voice that isn't installed here", "Nils, Standard quality"
        ])
    }

    /// A folder inside another names the outer folder's voice as the one that
    /// reads, unless that voice isn't installed here.
    func testTheVoiceSetFurtherOutIsNamedWithItsPlace() throws {
        let shelf = try PlaybackScopeShelf(self, scope: PlaybackScope(speech: PlaybackChoices(voiceID: "voice.tamsin")))
        let series = model(of: addSeries(PlaybackScope(speech: PlaybackChoices()), to: shelf), in: shelf)
        XCTAssertEqual(series.voiceChoices.first?.label, "Use the voice of the folder Fiction (Tamsin)")
        series.voices = [Self.voices[1]]
        XCTAssertEqual(
            series.voiceChoices.first?.label, "Use the global setting (Orla)", "a reader passes over a voice that isn't installed"
        )
    }

    // MARK: - Books With Settings of Their Own

    /// The books that keep their own are counted, for the kinds that are on,
    /// and lose it together once asked for; one open in a reader follows the
    /// folder at once, and nothing else in the library changes.
    func testTheBooksThatKeepTheirOwnAreCountedAndCanLoseIt() throws {
        let (shelf, model) = try makeModel(PlaybackScope(speech: PlaybackChoices(speed: 300)))
        XCTAssertNil(model.exceptions, "no book keeps any yet")
        var second = shelf.add("Second Book", in: "Fiction/Series")
        var recording = PlaybackScopeShelf.book("Recording", .audio, in: "Fiction")
        var elsewhere = shelf.add("Elsewhere", in: "")
        second.localPitch = 0.7
        recording.localWPM = 2
        elsewhere.localWPM = 400
        shelf.library.library.folders.append(BookFolder(name: "Series", parentPath: "Fiction"))
        shelf.library.library.books = [shelf.book, second, recording, elsewhere]
        shelf.library.updateLocalVoiceAndSpeed(bookID: shelf.book.id, voiceID: nil, wpm: 500)
        let reader = shelf.open()
        XCTAssertEqual(reader.speechService.wordsPerMinute, 500)

        let exceptions = try XCTUnwrap(model.exceptions)
        XCTAssertEqual(exceptions.count, "2 books", "the recording's own speed isn't the folder's concern: audio is off")
        XCTAssertEqual(exceptions.bookIDs, [shelf.book.id, second.id])
        var said: [String] = []
        model.announceAfterClosing = { said.append($0) }
        model.removeOwnSettings(of: exceptions)

        XCTAssertEqual(said, ["Own settings removed: 2 books"])
        XCTAssertEqual(reader.speechService.wordsPerMinute, 300, "the open book follows the folder")
        XCTAssertFalse(reader.keepsOwnPlayback)
        XCTAssertEqual(shelf.library.library.books.map(\.keepsOwnPlayback), [false, false, true, true])
        XCTAssertEqual(model.exceptions, PlaybackScopeModel.Exceptions(bookIDs: [], count: "0 books"), "the line stays, with nothing left")
        model.removeOwnSettings(of: exceptions)
        XCTAssertEqual(said.count, 1, "nothing is said when nothing is removed")
    }

    /// The Reading List counts only the books on it.
    func testTheReadingListCountsItsOwnBooks() throws {
        let shelf = try PlaybackScopeShelf(self, scope: PlaybackScope())
        let other = shelf.add("Off the List", in: "Fiction")
        for book in [shelf.book, other] {
            shelf.library.updateLocalVoiceAndSpeed(bookID: book.id, voiceID: nil, wpm: 400)
        }
        shelf.library.addToReadingList([shelf.book.id])
        let list = model(of: .readingList, in: shelf)
        XCTAssertNil(list.exceptions, "the list has no settings of its own yet")
        list.setOn(.speech, true)
        XCTAssertEqual(list.exceptions?.bookIDs, [shelf.book.id])
    }
}
