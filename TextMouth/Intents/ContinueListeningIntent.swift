import AppIntents

/// Continue Listening as an action in Shortcuts and Siri (FR128): goes on
/// with the open book, or else opens the one last read and plays it. It
/// answers nothing, since the book itself is the answer: for an action that
/// plays audio the system keeps its own voice out of the way.
struct ContinueListeningIntent: AudioPlaybackIntent {
    // Translators: Title of an action in Shortcuts and Siri: goes on playing the book last listened to. Title case.
    static let title = LocalizedStringResource("action.continueListening", defaultValue: "Continue Listening", table: "Intents")

    /// Plays without bringing TextMouth to the front.
    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppActions.continueListening()
        return .result()
    }
}
