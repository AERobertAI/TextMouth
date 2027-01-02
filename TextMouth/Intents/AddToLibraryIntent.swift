import AppIntents

/// Add to Library as an action in Shortcuts, and so in the share sheet
/// (FR128): adds books, audio files, and whatever else TextMouth reads to the
/// library's top folder, and opens none of them.
struct AddToLibraryIntent: AppIntent {
    // Translators: Title of an action in Shortcuts. Title case.
    static let title = LocalizedStringResource("common.addToLibrary", defaultValue: "Add to Library", table: "Intents")
    /// A locked iPhone is unlocked before its library is added to.
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    /// The files to add.
    @Parameter(
        // Translators: Name of the files an action in Shortcuts takes. Title case.
        title: LocalizedStringResource("action.files", defaultValue: "Files", table: "Intents")
    )
    var files: [IntentFile]

    static var parameterSummary: some ParameterSummary {
        // Translators: An action in the Shortcuts editor, with what it adds to fill in. %@: files, or a web address.
        Summary("Add \(\.$files) to the library", table: "Intents") // l10n: action.addToLibrarySummary
    }

    /// Adds without bringing TextMouth to the front. The library tells the end
    /// of the import itself, as of any.
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let words = try await AppActions.add(files)
        return .result(dialog: "\(words)")
    }
}
