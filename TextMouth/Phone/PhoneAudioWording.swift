import Foundation
import TextMouthBase

/// The words the iPhone's audio session says to the listener.
enum PhoneAudioWording {
    /// Said when Play can't take the audio, as during a phone call: the session
    /// refused to activate, so nothing would be heard (the engineer's review,
    /// F7). The book stays as it was, and Play tries again.
    static var cannotPlayNow: String {
        // Translators: Announcement when Play fails on the iPhone because a phone call or another app holds the audio.
        InterfaceText.line("phoneAudio.cannotPlayNow", "Can't play: a call or another app is using the audio.")
    }
}
