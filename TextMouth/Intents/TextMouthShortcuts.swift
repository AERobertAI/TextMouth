import AppIntents

/// The actions that Shortcuts, Spotlight, and Siri offer as soon as TextMouth
/// is installed (FR128), each with what a listener says to Siri for it.
struct TextMouthShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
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
