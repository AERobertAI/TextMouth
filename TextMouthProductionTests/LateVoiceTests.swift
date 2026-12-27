import Combine
import XCTest
@testable import TextMouth

/// What speech and Settings do with answers that arrive after the reader
/// opens. The voice is only a stand-in for the replies. Nothing speaks.
@MainActor
final class LateVoiceTests: XCTestCase {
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

        catalog.listNow()
        let tookVoice = await eventually(timeout: 5) { speech.currentVoice === voice }
        XCTAssertTrue(tookVoice, "Speech missed the catalog's answer for \(identifier)")
        XCTAssertEqual(speech.openingChunkSize, 1_000)
        catalog.listNow()
        service.answer()
        // Give a duplicate listing's notice a chance to reach the main queue.
        await withCheckedContinuation { (next: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { next.resume() }
        }
        XCTAssertEqual(notices, 1, "Only a newly answered question needs a notice")
    }
}
