import Foundation
import TextMouthBase
import TextMouthParsers

// MARK: - The Words a Search Result Gives Itself

/// The words of Search in Book that a result gives itself (`BookSearchResult`):
/// its context and place, and a timed result's label. The rest of Search in
/// Book's words are this enum's too, declared beside the sheet that speaks
/// them (`BookSearchView.swift`).
package enum BookSearchWording {
    /// A timed result's label: its context and place, then the time it is heard.
    package static func timedLabel(_ context: String, spokenTime: String) -> String {
        // Translators: VoiceOver label and rotor entry of a search result in a transcribed audiobook. %1$@ is the match with its context and place, and %2$@ is the time it is heard, spoken.
        InterfaceText.line("bookSearch.timedLabel", "\(context), at \(spokenTime)")
    }

    /// A result's context, then the heading that holds it.
    package static func contextAndLocation(_ context: String, location: String?) -> String {
        guard let location else { return context }
        return SentenceWording.commaJoined([context, location])
    }
}
