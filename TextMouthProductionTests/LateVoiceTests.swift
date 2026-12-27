import Combine
import XCTest
@testable import TextMouth

/// What speech and Settings do with answers that arrive after the reader
/// opens. The voice is only a stand-in for the replies. Nothing speaks.
@MainActor
final class LateVoiceTests: XCTestCase {
    /// A start can reach the main queue ahead of the notice. A reply in
    /// the cache cannot change the voice of words already handed over.
    func testShortPassagesLastUntilSpeechCanTakeTheReplyOnMain() throws {
        let voice = try OfflineRenderProbe.compactVoice()
        let identifier = OfflineRenderProbe.compactVoiceIdentifier
        let cases: [(String?, Bool)] = [(identifier, true), (nil, true), (nil, false)]
        for (saved, listed) in cases {
            let service = GatedVoiceService(naming: voice)
            defer { service.answer() }
            let lookup = VoiceLookup(deadline: 0, askService: service.ask)
            let defaults = makeSandboxedPreferences("LateVoiceInFlight")
            defaults.set(saved, forKey: "selectedVoiceID")
            let speech = makeSilentSpeech(defaults: defaults, lookup: lookup)
            let question = saved.map(VoiceLookup.Question.identifier) ?? .language("en-US")

            // Watch only the fake's in-memory reply, without turning the main
            // queue as eventually would. The notice must still be in flight.
            service.answer()
            let deadline = DispatchTime.now() + 5
            while lookup.knownVoice(question) == nil && DispatchTime.now() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
            XCTAssertTrue(lookup.knownVoice(question) === voice)
            XCTAssertNil(speech.currentVoice)
            XCTAssertEqual(speech.openingChunkSize, 200)
            // A refresh can arrive first. It lists the same voice by
            // identifier, even when the pending reply was for a language.
            lookup.remember(listed ? [voice] : [])
            XCTAssertTrue(eventually(within: 5) { speech.openingChunkSize == 1_000 })
            if listed {
                XCTAssertTrue(speech.currentVoice === voice)
            } else {
                XCTAssertNil(speech.currentVoice, "The voice was no longer installed")
            }
        }
    }

    /// Another reader can get US English before the saved choice here has
    /// answered. Its notice must not end this reader's wait for that choice.
    func testAnotherReadersEnglishReplyWaitsForTheSavedAnswer() async throws {
        let voice = try OfflineRenderProbe.compactVoice()
        let saved = GatedVoiceService(naming: nil)
        defer { saved.answer() }
        let english = VoiceLookup.Question.language("en-US")
        let lookup = VoiceLookup(deadline: 0) { question in
            question == english ? voice : saved.ask(question)
        }
        let defaults = makeSandboxedPreferences("OtherReadersVoice")
        defaults.set("missing.voice", forKey: "selectedVoiceID")
        let speech = makeSilentSpeech(defaults: defaults, lookup: lookup)
        _ = lookup.voice(english)
        let learned = await eventually(timeout: 5) { lookup.knownVoice(english) === voice }
        XCTAssertTrue(learned)
        NotificationCenter.default.post(name: VoiceLookup.answeredLateNotification, object: lookup)
        XCTAssertNil(speech.currentVoice)
        XCTAssertEqual(speech.openingChunkSize, 200)

        saved.answer()
        let applied = await eventually(timeout: 5) { speech.currentVoice === voice }
        XCTAssertTrue(applied)
        XCTAssertEqual(speech.openingChunkSize, 1_000)
    }

    /// Both Settings views observe this model. Nothing is listed or edited
    /// during the wait, so only the reply can make the rows redraw.
    func testSettingsPublishesTheSelectedVoiceWhenItsAnswerArrives() async throws {
        let voice = try OfflineRenderProbe.compactVoice()
        let service = GatedVoiceService(naming: voice)
        defer { service.answer() }
        let lookup = VoiceLookup(deadline: 0, askService: service.ask)
        let catalog = VoiceCatalog(feeding: lookup, notificationCenter: NotificationCenter(), listVoices: { [] })
        let defaults = makeSandboxedPreferences("LateSettingsVoice")
        defaults.set(OfflineRenderProbe.compactVoiceIdentifier, forKey: "selectedVoiceID")
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: defaults, voiceCatalog: catalog
        )
        settings.observeVoiceCatalog()
        XCTAssertNil(settings.selectedVoice)
        var showedVoice = false
        let observer = settings.objectWillChange.sink { showedVoice = settings.selectedVoice === voice }
        defer { observer.cancel() }

        service.answer()
        let redrew = await eventually(timeout: 5) { showedVoice }
        XCTAssertTrue(redrew, "Settings never refreshed the Voice, Language and Quality rows")
        XCTAssertEqual(service.questions, [.identifier(OfflineRenderProbe.compactVoiceIdentifier)])
        XCTAssertEqual(catalog.listingCount, 0)
    }

    /// The service that was already open must take a late fallback, both
    /// with no saved choice and when that choice is reported missing late.
    func testSpeechTakesLateUSEnglishWithoutAskingForAMissingVoiceAgain() async throws {
        let voice = try OfflineRenderProbe.compactVoice()
        let fallback = VoiceLookup.Question.language("en-US")
        for saved in [nil, "missing.voice"] {
            let service = GatedVoiceService(naming: voice)
            defer { service.answer() }
            let lookup = VoiceLookup(deadline: 0) { question in
                let reply = service.ask(question)
                return question == fallback ? reply : nil
            }
            let defaults = self.makeSandboxedPreferences("LateEnglish")
            defaults.set(saved, forKey: "selectedVoiceID")
            let speech = makeSilentSpeech(defaults: defaults, lookup: lookup)
            XCTAssertNil(speech.currentVoice)
            service.answer()
            let applied = await eventually(timeout: 5) { speech.currentVoice === voice }
            XCTAssertTrue(applied, "No fallback for \(String(describing: saved)) after \(service.questions)")
            let expected = saved.map { [VoiceLookup.Question.identifier($0)] } ?? []
            XCTAssertEqual(service.questions, expected + [fallback])
            XCTAssertEqual(defaults.string(forKey: "selectedVoiceID"), saved)
        }
    }

    /// Let each question time out separately. The short passages last
    /// through the second wait and end even when both voices are missing.
    func testShortPassagesEndAfterTwoAnswersOfNoVoice() async {
        let saved = GatedVoiceService(naming: nil)
        let english = GatedVoiceService(naming: nil)
        defer { saved.answer(); english.answer() }
        let lookup = VoiceLookup(deadline: 0) { question in
            (question == .identifier("missing.voice") ? saved : english).ask(question)
        }
        let defaults = makeSandboxedPreferences("NoLateVoice")
        defaults.set("missing.voice", forKey: "selectedVoiceID")
        let speech = makeSilentSpeech(defaults: defaults, lookup: lookup)
        XCTAssertEqual(speech.openingChunkSize, 200)
        saved.answer()
        let asked = await eventually(timeout: 5) { english.questions == [.language("en-US")] }
        XCTAssertTrue(asked)
        XCTAssertEqual(speech.openingChunkSize, 200)
        english.answer()
        let resumed = await eventually(timeout: 5) { speech.openingChunkSize == 1_000 }
        XCTAssertTrue(resumed)
        XCTAssertNil(speech.currentVoice)
        XCTAssertEqual(saved.questions, [.identifier("missing.voice")])
        XCTAssertEqual(english.questions, [.language("en-US")])
    }

    /// A catalog listing can answer before a held identifier lookup. Speech
    /// must not wait for the held thread, even if it will return no voice.
    func testTheCatalogCanAnswerForTheSavedVoiceWhileTheServiceIsHeld() async throws {
        let voice = try OfflineRenderProbe.compactVoice()
        let identifier = OfflineRenderProbe.compactVoiceIdentifier
        let service = GatedVoiceService(naming: nil)
        defer { service.answer() }
        let lookup = VoiceLookup(deadline: 0, askService: service.ask)
        let defaults = makeSandboxedPreferences("VoiceFromList")
        defaults.set(identifier, forKey: "selectedVoiceID")
        let speech = makeSilentSpeech(defaults: defaults, lookup: lookup)
        XCTAssertNil(speech.currentVoice)
        XCTAssertEqual(speech.openingChunkSize, 200)
        let catalog = VoiceCatalog(feeding: lookup, notificationCenter: NotificationCenter(), listVoices: { [voice] })
        var notices = 0
        let observer = NotificationCenter.default.publisher(for: VoiceLookup.answeredLateNotification, object: lookup)
            .sink { _ in notices += 1 }
        defer { observer.cancel() }

        // The worker can finish as the list arrives and clear the wait.
        // A Play already queued must then find the catalog's voice in use.
        catalog.listNow()
        XCTAssertTrue(speech.currentVoice === voice, "Speech missed the catalog's answer for \(identifier)")
        XCTAssertEqual(speech.openingChunkSize, 1_000)
        catalog.listNow()
        service.answer()
        // Give a duplicate listing's notice a chance to reach the main queue.
        await waitForMainQueueTurnAsync()
        XCTAssertEqual(notices, 1, "Only a newly answered question needs a notice")
    }
}
