import AVFoundation
import UIKit

/// The cue before a punch-in records on the iPhone (FR53, phase E3): the
/// editor's sentences go to VoiceOver through it, and its count-in waits for
/// VoiceOver to finish the sentence said last, then sounds the tone made in
/// the app (`PhoneCountInTone`), so neither the voice nor the tone is in the
/// take. The Mac gives its sentence a second and a half and plays a system
/// sound; a phone's microphone sits beside its speaker, and VoiceOver's
/// sentence before a punch-in is a long one.
///
/// Nothing here has run on an iPhone. Unverified, and on the hand-check
/// list: that iOS reports the sentence finished in its own words, and that
/// the tone is heard through the route the recording uses.
@MainActor
final class PhonePunchInCue {
    /// The longest the count-in waits for VoiceOver, in seconds: a sentence
    /// never reported finished must not hold a recording back for good.
    static let longestWait: TimeInterval = 12

    /// What was said, and whether VoiceOver has finished it.
    private var watch = PhoneSpokenSentenceWatch()
    /// The observer of VoiceOver's reports, kept for the cue's life.
    private var finishObserver: NSObjectProtocol?
    /// The tone's player, kept until the tone has ended.
    private var player: AVAudioPlayer?

    /// A cue that hears VoiceOver's reports from now on.
    init() {
        // Told on the main queue; only the announcement's words cross.
        finishObserver = NotificationCenter.default.addObserver(
            forName: UIAccessibility.announcementDidFinishNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let sentence = notification.userInfo?[UIAccessibility.announcementStringValueUserInfoKey] as? String
            MainActor.assumeIsolated { self?.watch.finished(sentence) }
        }
    }

    /// Says `sentence` through VoiceOver, as the phone's announcer does, and
    /// notes it, so the count-in can wait for it.
    func say(_ sentence: String) {
        if UIAccessibility.isVoiceOverRunning {
            watch.said(sentence)
        }
        PhoneAnnouncer.say(sentence)
    }

    /// The count-in: waits while VoiceOver still speaks the sentence said
    /// last, for at most `longestWait`, then plays the tone and returns once
    /// it has ended, so it is never in the take.
    func countIn() async {
        let deadline = Date().addingTimeInterval(Self.longestWait)
        while UIAccessibility.isVoiceOverRunning, !watch.isSpoken, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        // A sentence never reported is waited for no longer.
        watch.finished(nil)
        await playTone()
    }

    /// Plays the tone from memory and waits for it to end, and a moment
    /// more for the room to fall quiet. A tone that can't be played is
    /// skipped: the recording begins without it.
    private func playTone() async {
        // The bytes are a WAVE file made in the app a line away, never a file of the listener's.
        let made = try? AVAudioPlayer(data: PhoneCountInTone.waveFile, fileTypeHint: AVFileType.wav.rawValue) // lint-ok: plays PhoneCountInTone's own linear PCM bytes, no file from an import
        guard let tone = made else { return }
        player = tone
        tone.play()
        try? await Task.sleep(for: .milliseconds(Int(PhoneCountInTone.duration * 1_000) + 150))
        player = nil
    }
}
