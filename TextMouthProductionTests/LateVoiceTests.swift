import Combine
import XCTest
@testable import TextMouth

/// What speech and Settings do with answers that arrive after the reader
/// opens. The voice is only a stand-in for the replies. Nothing speaks.
@MainActor
final class LateVoiceTests: XCTestCase {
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
        let catalog = VoiceCatalog(feeding: lookup, notificationCenter: NotificationCenter(), listVoices: { [voice] })
        var notices = 0
        let observer = NotificationCenter.default.publisher(for: VoiceLookup.answeredLateNotification, object: lookup)
            .sink { _ in notices += 1 }
        defer { observer.cancel() }

        catalog.listNow()
        let tookVoice = await eventually(timeout: 5) { speech.currentVoice === voice }
        XCTAssertTrue(tookVoice, "Speech missed the catalog's answer for \(identifier)")
        catalog.listNow()
        service.answer()
        // Give a duplicate listing's notice a chance to reach the main queue.
        await withCheckedContinuation { next in DispatchQueue.main.async { next.resume() } }
        XCTAssertEqual(notices, 1, "Only a newly answered question needs a notice")
    }
}
