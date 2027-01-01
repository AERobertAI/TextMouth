import AppIntents

/// The actions that Shortcuts, Spotlight, and Siri offer as soon as TextMouth
/// is installed (FR128), each with what a listener says to Siri for it. An
/// action that is not named here needs a use of its own in the app, or the
/// build that ships drops it (`AppActions.install(_:)`). Apple allows ten.
struct TextMouthShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ContinueListeningIntent(),
            phrases: [
                // Translators: Said to Siri, so as people speak. %@: TextMouth.
                "Continue listening in \(.applicationName)", // l10n: siri.continueListening
            ],
            // Translators: Title of an action in Shortcuts and Siri: goes on playing the book last listened to. Title case.
            shortTitle: LocalizedStringResource("action.continueListening", defaultValue: "Continue Listening", table: "Intents"),
            systemImageName: "play"
        )
        AppShortcut(
            intent: PauseIntent(),
            phrases: [
                // Translators: Said to Siri, so as people speak. %@: TextMouth.
                "Pause \(.applicationName)", // l10n: siri.pause
            ],
            // Translators: Title of an action in Shortcuts and Siri.
            shortTitle: LocalizedStringResource("common.pause", defaultValue: "Pause", table: "Intents"),
            systemImageName: "pause"
        )
        AppShortcut(
            intent: SetSleepTimerIntent(),
            phrases: [
                // Translators: Said to Siri, so as people speak. %@: TextMouth.
                "Set a sleep timer in \(.applicationName)", // l10n: siri.setSleepTimer
            ],
            // Translators: Title of an action in Shortcuts and Siri. Title case.
            shortTitle: LocalizedStringResource("action.setSleepTimer", defaultValue: "Set Sleep Timer", table: "Intents"),
            systemImageName: "moon.zzz"
        )
        AppShortcut(
            intent: OpenBookIntent(),
            phrases: [
                // Translators: Said to Siri, which then asks which book. %@: TextMouth.
                "Open a book in \(.applicationName)", // l10n: siri.openBook
            ],
            // Translators: Title of an action in Shortcuts and Siri: opens a book of the library. Title case.
            shortTitle: LocalizedStringResource("action.openBook", defaultValue: "Open Book", table: "Intents"),
            systemImageName: "book"
        )
        AppShortcut(
            intent: WhereAmIIntent(),
            phrases: [
                // Translators: Asked of Siri aloud, so as people speak. %@: TextMouth.
                "Where am I in \(.applicationName)", // l10n: siri.whereAmI
            ],
            // Translators: Title of an action in Shortcuts and Siri.
            shortTitle: LocalizedStringResource("common.whereAmI", defaultValue: "Where Am I?", table: "Intents"),
            systemImageName: "location"
        )
    }
}
