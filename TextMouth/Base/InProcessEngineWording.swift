import Foundation

/// The sentences of `InProcessEngine`, the iPhone's way of running a C
/// library inside the app (DR34): a call that ran past its time limit and was
/// abandoned, and every call refused after it until TextMouth is closed and
/// opened again. Each names its work with the phrase its engine was made
/// with, such as "the braille translation", so that another library's engine
/// says its own. A sentence is read after an import's own words ("Could not
/// import “book.brf”. Reading its text failed: "), so none names the file.
///
/// The remedy is closing TextMouth and opening it again, never just opening
/// it: an iPhone app left in the background keeps its process, abandoned
/// thread and all, so a listener who only switched back to TextMouth would
/// hear the same refusal (the review of November 16, finding 1).
package enum InProcessEngineWording {
    /// A call refused because an earlier one was abandoned: "TextMouth
    /// stopped the braille translation earlier because it took too long,
    /// and won't try again until TextMouth is closed and opened again."
    package static func refused(_ work: String) -> String {
        // Translators: Said when a library call inside the iPhone app is refused because an earlier one was abandoned for taking too long. %@ is the work's name, such as "the braille translation" (English until its area converts). Read after an import's own words.
        InterfaceText.line("inProcessEngine.refused", "TextMouth stopped \(work) earlier because it took too long, and won't try again until TextMouth is closed and opened again.")
    }
}
