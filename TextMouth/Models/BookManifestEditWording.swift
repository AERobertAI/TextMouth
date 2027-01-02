import Foundation
import TextMouthBase
import TextMouthParsers

/// The words of Edit Manifest in Default Editor and Edit Manifest With…
/// (FR17): the commands, the explanation given the first time, the app
/// chooser, and what VoiceOver hears as an edit is taken or refused, each
/// built once for the screen and VoiceOver alike. The buttons are Edit
/// Text's (`BookTextEditWording`), and a manifest's problems are said in
/// the words an import uses (`AudioManifestProblem`).
enum BookManifestEditWording {
    // MARK: Commands

    /// The command that opens a book's manifest in the default app for JSON.
    static var editTitle: String {
        // Translators: Menu item. Opens manifest.json in default JSON app.
        InterfaceText.line("bookManifestEdit.editTitle", "Edit Manifest in Default Editor")
    }
    /// The command that opens it in an app the user chooses.
    static var editWithTitle: String {
        // Translators: Menu item. Opens app chooser for manifest.json. Ellipsis shows a chooser follows.
        InterfaceText.line("bookManifestEdit.editWithTitle", "Edit Manifest With…")
    }

    // MARK: The First Time

    /// The title of the explanation given the first time Edit Manifest is used.
    static func explanationTitle(bookTitle: String) -> String {
        // Translators: First-time Edit Manifest alert title. %@: book title.
        InterfaceText.line("bookManifestEdit.explanationTitle", "Edit the Manifest of \(bookTitle)?")
    }

    /// What the Mac's explanation says will happen: five whole sentences,
    /// joined the way the language joins sentences.
    static var explanation: String {
        explanation(
            // Translators: Edit Manifest explanation, sentence 1. manifest.json: file name, keep as is.
            opening: InterfaceText.line("bookManifestEdit.explanation.editor", "TextMouth opens the book's manifest.json in your text editor."),
            // Translators: Edit Manifest explanation 3. Use macOS names for TextEdit, Smart Quotes, Edit, Substitutions.
            editorAdvice: [InterfaceText.line("bookManifestEdit.explanation.quotation", "Type straight quotation marks: in TextEdit, turn off Smart Quotes under Edit, Substitutions.")]
        )
    }

    /// What the iPhone's editor says above the manifest the first time Edit
    /// Manifest… is used there (FR84): the Mac's explanation, but for its
    /// first sentence, since the manifest opens inside TextMouth, and
    /// without the advice about TextEdit, since TextMouth's own editor
    /// types straight quotation marks.
    static var explanationInApp: String {
        explanation(
            // Translators: Edit Manifest explanation, sentence 1, iPhone editor. manifest.json: file name, keep as is.
            opening: InterfaceText.line("bookManifestEdit.explanation.inApp", "This is the book's manifest.json."),
            editorAdvice: []
        )
    }

    /// An explanation that begins with `opening`, the sentence that says
    /// where the manifest opens, gives `editorAdvice` about the editor it
    /// opens in after what the manifest lists, and ends as both apps end.
    private static func explanation(opening: String, editorAdvice: [String]) -> String {
        SentenceWording.joined([
            opening,
            // Translators: Edit Manifest explanation, sentence 2.
            InterfaceText.line("bookManifestEdit.explanation.headings", "It lists the book's tracks in play order, each with its heading's title. You can reorder, retitle, and group them under headings of your own, and set the pauses between them."),
        ] + editorAdvice + [
            // Translators: Edit Manifest explanation, sentence 4.
            InterfaceText.line("bookManifestEdit.explanation.rearranges", "When you save, TextMouth checks the manifest and rearranges the book, keeping your place in its track."),
            // Translators: Last sentence of Edit Manifest and Edit Text first-time explanations.
            InterfaceText.line("common.thisExplanationAppearsOnlyOnce", "This explanation appears only once."),
        ])
    }

    // MARK: Choosing the App

    /// The app chooser's title and message.
    static var appPanelTitle: String {
        // Translators: Title of app chooser panel for manifest.json.
        InterfaceText.line("bookManifestEdit.appPanelTitle", "Edit Manifest With")
    }
    static func appPanelMessage(bookTitle: String) -> String {
        // Translators: App chooser message to edit manifest.json. %@: book title.
        InterfaceText.line("bookManifestEdit.appPanelMessage", "Choose the app to edit the manifest of \(bookTitle) with.")
    }

    // MARK: What VoiceOver Hears

    /// An edit was taken as the book's arrangement.
    static var updated: String {
        // Translators: Announced after edited manifest.json is accepted.
        InterfaceText.line("bookManifestEdit.updated", "Manifest updated")
    }

    /// Why an edit was not taken: `problem`, a manifest's problem as an
    /// import says it, as in "Manifest not updated: manifest.json is not
    /// valid JSON: … Fix it in your editor and save again; until then,
    /// Harbour Pilots keeps its headings."
    static func notTaken(problem: String, bookTitle: String) -> String {
        // Translators: Announced when edited manifest.json is refused. %1$@: reason sentence, may be in English. %2$@: book title.
        InterfaceText.line("bookManifestEdit.notTaken", "Manifest not updated: \(problem) Fix it in your editor and save again; until then, \(bookTitle) keeps its headings.")
    }

    /// Edit Manifest has ended because a copy took the book's place, as a
    /// temporary book's does in the library (FR131): what is saved in the
    /// old file from now on would never be taken. With what to do instead.
    static func stoppedBookReplaced(bookTitle: String) -> String {
        SentenceWording.joined([
            // Translators: Edit Manifest stopped announcement (book replaced), sentence 1. %@: book title. Edit Manifest: menu item.
            InterfaceText.line("bookManifestEdit.stoppedBookReplaced.since", "Edit Manifest has stopped for \(bookTitle), since a new copy replaced it."),
            // Translators: Edit Manifest stopped announcement, sentence 2. Edit Manifest: menu item.
            InterfaceText.line("bookManifestEdit.stoppedBookReplaced.choose", "Choose Edit Manifest again to edit the new copy's manifest."),
        ])
    }

    /// The book is not an audiobook of tracks, so it has no manifest to edit.
    static func noManifest(bookTitle: String) -> String {
        // Translators: Message when book has no manifest. %@: book title.
        InterfaceText.line("bookManifestEdit.noManifest", "\(bookTitle) isn't an audiobook of tracks, so it has no manifest to edit.")
    }

    /// The book's files are only in the cloud (FR02).
    static func inCloud(bookTitle: String) -> String {
        LibraryCloudWording.notDownloaded(titles: [bookTitle])
    }

    /// The manifest could not be written or read, with why.
    static func cannotBegin(bookTitle: String, reason: String) -> String {
        // Translators: Error preparing manifest to edit. %1$@: book title. %2$@: reason, a sentence.
        InterfaceText.line("bookManifestEdit.cannotBegin", "The manifest of \(bookTitle) can't be edited: \(reason)")
    }

    /// Why an edited manifest that gives sections was not taken: a
    /// manifest arranges a book's tracks, and only TextMouth writes
    /// sections, for a converted DAISY book.
    static var sectionsGiven: String {
        SentenceWording.joined([
            // Translators: Refused manifest.json reason, sentence 1. manifest.json: file name, keep as is. DAISY: book format.
            InterfaceText.line("bookManifestEdit.sectionsGiven.segments", "manifest.json has segments, which TextMouth writes only for a DAISY book it converts."),
            // Translators: Refused manifest.json reason, sentence 2 (segments).
            InterfaceText.line("bookManifestEdit.sectionsGiven.audiobook", "Remove them: an audiobook of tracks is arranged with tracks."),
        ])
    }

    /// Why a manifest could not be read once it was readied for editing.
    static var unreadable: String {
        // Translators: Reason edited manifest.json couldn't be read. manifest.json: file name, keep as is.
        InterfaceText.line("bookManifestEdit.unreadable", "manifest.json could not be read.")
    }

    /// The editor could not be opened, with why.
    static func openFailed(bookTitle: String, reason: String) -> String {
        // Translators: Error opening editor for manifest.json. %1$@: book title. %2$@: system reason.
        InterfaceText.line("bookManifestEdit.openFailed", "Couldn't open the manifest of \(bookTitle): \(reason)")
    }
}
