import AppIntents
import TextMouthBase

/// Add from URL as an action in Shortcuts and Siri (FR128): adds the book or
/// the page at a web address to the library, by the checks of the app's own
/// sheet. What the sheet warns of before Add is pressed, the action asks about
/// before anything is fetched.
struct AddFromURLIntent: AppIntent {
    // Translators: Title of an action in Shortcuts. Title case.
    static let title = LocalizedStringResource("addFromURL.sheetTitle", defaultValue: "Add from URL", table: "Intents")
    /// A locked iPhone is unlocked before its library is added to.
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    /// The address of the book or the page.
    @Parameter(
        // Translators: Name of the address an action in Shortcuts takes.
        title: LocalizedStringResource("addFromURL.addressLabel", defaultValue: "Web address", table: "Intents")
    )
    var address: URL

    static var parameterSummary: some ParameterSummary {
        // Translators: An action in the Shortcuts editor, with what it adds to fill in. %@: files, or a web address.
        Summary("Add \(\.$address) to the library", table: "Intents") // l10n: action.addToLibrarySummary
    }

    /// Adds without bringing TextMouth to the front. The library tells the end
    /// of the import itself, as of any.
    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let sheet = try await AppActions.addFromURLSheet(for: address)
        if !sheet.notes.isEmpty { try await agree(to: SentenceWording.joined(sheet.notes)) }
        let words = try await AppActions.pressAdd(in: sheet)
        return .result(dialog: "\(words)")
    }

    /// Asks whether to add in spite of `warnings`. A Mac older than macOS 15
    /// has no such question for an action, so there they are why nothing is
    /// added.
    private func agree(to warnings: String) async throws {
        guard #available(macOS 15, *) else { throw ActionRefusal(words: warnings) }
        try await requestConfirmation(actionName: .add, dialog: "\(warnings)")
    }
}
