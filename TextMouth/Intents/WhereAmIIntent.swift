import AppIntents

/// Where Am I? as an action in Shortcuts and Siri (FR128): gives back the
/// book, the heading, the percentage, and the time left, in the words of the
/// app's own command, and leaves saying them to whoever asked. TextMouth
/// itself says nothing, so that they are heard once with VoiceOver on.
struct WhereAmIIntent: AppIntent {
    // Translators: Title of an action in Shortcuts and Siri.
    static let title = LocalizedStringResource("common.whereAmI", defaultValue: "Where Am I?", table: "Intents")

    /// Answers without bringing TextMouth to the front.
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let words = AppActions.whereAmI()
        // As a value in the dialog, so that a percent sign in a title stays one.
        return .result(value: words, dialog: "\(words)")
    }
}
