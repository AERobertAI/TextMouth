import AppIntents

/// Why an action of TextMouth's did nothing (FR128), in the sentence that the
/// app itself says for it. Siri and Shortcuts show it as it is.
struct ActionRefusal: Error, CustomLocalizedStringResourceConvertible {
    /// The app's sentence, in the language TextMouth speaks.
    let words: String

    /// The sentence as a value, so that a percent sign in a title stays one.
    var localizedStringResource: LocalizedStringResource { "\(words)" }
}
