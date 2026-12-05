import Foundation
import TextMouthBase

/// The sentence of an abandoned call, which names the watchdog's words (`WatchedProcess`, the app's): it stays in the
/// app, above TextMouthBase, where the rest of `InProcessEngineWording` is (FR76).
extension InProcessEngineWording {
    /// A call abandoned past its limit: "TextMouth stopped the braille
    /// translation because it ran longer than 11 seconds, and won't try
    /// again until TextMouth is closed and opened again." The reason is the
    /// watchdog's own words (`WatchedProcess.KillReason.tookTooLong`), as the
    /// Mac says them when it stops its helper; the seconds are at least one,
    /// since a call whose time was already spent when it began still ran for
    /// some.
    static func abandoned(_ work: String, seconds: TimeInterval) -> String {
        // `work` and `reason` are English fragments of other areas (the engine's
        // owner names its work; the watchdog words its reason) until those convert.
        let reason = WatchedProcess.KillReason.tookTooLong(seconds: max(1, seconds)).words // l10n: no (inside this sentence until the watchdog's area converts)
        // Translators: Said when a library call inside the iPhone app ran too long and was abandoned. %1$@ is the work's name, such as "the braille translation" (English until its area converts); %2$@ is why it was stopped, such as "it ran longer than 11 seconds" (English until the watchdog's area converts). Read after an import's own words.
        return InterfaceText.line("inProcessEngine.abandoned", "TextMouth stopped \(work) because \(reason), and won't try again until TextMouth is closed and opened again.")
    }
}
