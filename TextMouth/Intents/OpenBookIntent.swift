import AppIntents

/// Open Book as an action in Shortcuts and Siri (FR128): opens a book of the
/// library in its reader, which asks for a book's password as ever. It brings
/// TextMouth to the front, and the reader that comes up is the answer.
struct OpenBookIntent: OpenIntent {
    // Translators: Title of an action in Shortcuts and Siri: opens a book of the library. Title case.
    static let title = LocalizedStringResource("action.openBook", defaultValue: "Open Book", table: "Intents")
    /// A locked iPhone is unlocked first: the choice of books is a list of the
    /// listener's library.
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    /// The book to open.
    @Parameter(
        // Translators: What an action in Shortcuts asks for: a book of the library.
        title: LocalizedStringResource("common.book", defaultValue: "Book", table: "Intents"),
        // Translators: Siri's question when asked to open a book without its name.
        requestValueDialog: IntentDialog(LocalizedStringResource("action.whichBook", defaultValue: "Which book?", table: "Intents"))
    )
    var target: BookEntity

    static var parameterSummary: some ParameterSummary {
        // Translators: An action in the Shortcuts editor, with its book to choose. %@: the book.
        Summary("Open \(\.$target)", table: "Intents") // l10n: action.openBookSummary
    }

    /// Opens the book's reader.
    @MainActor
    func perform() async throws -> some IntentResult {
        try await AppActions.open(target.id)
        return .result()
    }
}
