import AppIntents

/// Pause as an action in Shortcuts and Siri (FR128): pauses the book that is
/// heard. It answers nothing, since silence is the answer.
struct PauseIntent: AudioPlaybackIntent {
    // Translators: Title of an action in Shortcuts and Siri.
    static let title = LocalizedStringResource("common.pause", defaultValue: "Pause", table: "Intents")

    /// Pauses without bringing TextMouth to the front.
    @MainActor
    func perform() async throws -> some IntentResult {
        AppActions.pause()
        return .result()
    }
}
