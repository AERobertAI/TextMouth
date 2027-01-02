import AppIntents

/// Set Sleep Timer as an action in Shortcuts and Siri (FR128): sets a timer
/// of so many minutes for the open book, plays the book if it is paused, and
/// answers with what the app's own Sleep Timer sheet says.
struct SetSleepTimerIntent: AppIntent {
    // Translators: Title of an action in Shortcuts and Siri. Title case.
    static let title = LocalizedStringResource("action.setSleepTimer", defaultValue: "Set Sleep Timer", table: "Intents")

    /// How long the timer runs.
    @Parameter(
        // Translators: Name of the number an action in Shortcuts takes.
        title: LocalizedStringResource("sleepTimerView.minutesFieldTitle", defaultValue: "Minutes", table: "Intents"),
        // Translators: Siri's question when a sleep timer was asked for without its minutes.
        requestValueDialog: IntentDialog(LocalizedStringResource("action.howManyMinutes", defaultValue: "How many minutes?", table: "Intents"))
    )
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        // Translators: An action in the Shortcuts editor, with its number to fill in. %@: the minutes.
        Summary("Set a sleep timer, minutes: \(\.$minutes)", table: "Intents") // l10n: action.setSleepTimerSummary
    }

    /// Sets the timer without bringing TextMouth to the front. Asks again for
    /// a number of minutes that the app's own field doesn't take.
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard AppActions.sleepTimerMinutes.contains(minutes) else {
            throw $minutes.needsValueError("\(SleepTimerView.customMinutesRangeHint)")
        }
        let words = try await AppActions.setSleepTimer(minutes: minutes)
        return .result(value: words, dialog: "\(words)")
    }
}
