import Foundation
import TextMouthBase

/// The words of the iPhone's editor (FR84) that the Mac has no line for: its
/// commands' names, its screen's titles, and its own question and refusal.
/// What an edit taken or refused says is the Mac's own
/// (`BookTextEditWording`, `BookManifestEditWording`,
/// `InterfaceTextOverridesWording`), but for the cleanup's rules, which the
/// Mac never saves itself; and Save, Cancel, and Discard are the words every
/// sheet uses.
enum PhoneFileEditorWording {
    // MARK: Commands

    /// The command that opens a book's text in the editor. The Mac's two
    /// commands name where the text opens ("Edit Text in Default Editor",
    /// "Edit Text With…"); the iPhone has one place.
    static var editText: String {
        // Translators: Command on the iPhone, in the reader's Book Actions menu and on a book's row in the Library. It opens the book's text in TextMouth's own editor. The ellipsis shows that a screen follows.
        InterfaceText.line("phoneFileEditor.editText", "Edit Text…")
    }

    /// The command that opens an audiobook of tracks' manifest in the editor.
    static var editManifest: String {
        // Translators: Command on the iPhone, in the reader's Book Actions menu and on a book's row in the Library. It opens the manifest of an audiobook made of tracks (the file manifest.json, which lists the tracks in order) in TextMouth's own editor. The ellipsis shows that a screen follows.
        InterfaceText.line("phoneFileEditor.editManifest", "Edit Manifest…")
    }

    /// What VoiceOver says of what Edit Interface Text… does on the iPhone.
    /// The Mac's hint says the file opens "in your editor", another app.
    static var editInterfaceTextHint: String {
        // Translators: VoiceOver hint of the Edit Interface Text button in the iPhone's Settings. The file is interface_text.json, which holds the person's own wording of TextMouth's interface; it opens in TextMouth's own editor.
        InterfaceText.line("phoneFileEditor.editInterfaceTextHint", "Opens the file of your own lines to edit here. If it has none for this language, it first fills in every line as it reads now.")
    }

    /// What VoiceOver says of what the Clean Up sheet's Edit Rules… does on
    /// the iPhone. The Mac's hint names the user's text editor, and there the
    /// copy can be deleted in Finder.
    static var editCleanupRulesHint: String {
        // Translators: VoiceOver hint of the Edit Rules button of the iPhone's Clean Up Transcript sheet. The rules open in TextMouth's own editor, whose Save button this language already names; saving an emptied text goes back to the rules that come with the app.
        InterfaceText.line("phoneFileEditor.editCleanupRulesHint", "Opens your copy of the rules to edit here, made from TextMouth's own rules the first time. To go back to TextMouth's own, delete all the text and save.")
    }

    // MARK: The Screen

    /// The editor's title over a book's text.
    static func textTitle(bookTitle: String) -> String {
        // Translators: Title of the iPhone's editor screen while it shows a book's text. %@ is the book's title.
        InterfaceText.line("phoneFileEditor.textTitle", "Text of \(bookTitle)")
    }

    /// The editor's title over a book's manifest.
    static func manifestTitle(bookTitle: String) -> String {
        // Translators: Title of the iPhone's editor screen while it shows the manifest of an audiobook made of tracks (the file that lists its tracks in order). %@ is the book's title.
        InterfaceText.line("phoneFileEditor.manifestTitle", "Manifest of \(bookTitle)")
    }

    /// The editor's title over the person's own interface lines.
    static var interfaceTextTitle: String {
        // Translators: Title of the iPhone's editor screen while it shows the file of the person's own wording of TextMouth's interface.
        InterfaceText.line("phoneFileEditor.interfaceTextTitle", "Interface Text")
    }

    /// The editor's title over the user's copy of the transcript cleanup's
    /// rules.
    static var cleanupRulesTitle: String {
        // Translators: Title of the iPhone's editor screen while it shows the rules that correct an audiobook's transcript (the command Clean Up Transcript).
        InterfaceText.line("phoneFileEditor.cleanupRulesTitle", "Cleanup Rules")
    }

    /// What VoiceOver calls the text being edited.
    static var textLabel: String {
        // Translators: VoiceOver label of the large text field of the iPhone's editor screen, which holds the text being edited.
        InterfaceText.line("phoneFileEditor.textLabel", "Text")
    }

    /// Cancel's question, when the text holds changes, which New from Text asks too, on the Mac as well.
    static var discardTitle: String {
        // Translators: Title of the alert shown when Cancel is pressed and there are changes that were not saved: in the iPhone's text editor, in its editor of a library view, and in New Book from Text on the iPhone and the Mac. Its buttons are Discard and Cancel.
        InterfaceText.line("phoneFileEditor.discardTitle", "Discard your changes?")
    }

    /// Why the cleanup's rules were not saved, when the text can't be used as
    /// rules: what is wrong with it, and, when one line is at fault, which
    /// (FR116).
    static func cleanupRulesNotSaved(_ text: TranscriptCleanupRuleSet.Unusable) -> String {
        guard let line = text.line else { return cleanupRulesNotSaved(reason: text.reason + ".") }
        // Translators: Shown and spoken in the iPhone's editor when the rules that correct a transcript were not saved, because of one line of the text. The first %@ is the number of that line, an identifier written without digit grouping. The second is the reason, a short technical phrase in English, such as "it is not valid JSON".
        return InterfaceText.line("phoneFileEditor.cleanupRulesNotSaved.atLine", "Couldn't save your rules file because of line \(String(line)): \(text.reason).")
    }

    /// Why the cleanup's rules were not saved.
    static func cleanupRulesNotSaved(reason: String) -> String {
        // Translators: Shown and spoken in the iPhone's editor when the rules that correct a transcript were not saved. %@ is the reason: a short technical phrase in English, such as "it is not valid JSON.", or a sentence from the system.
        InterfaceText.line("phoneFileEditor.cleanupRulesNotSaved", "Couldn't save your rules file: \(reason)")
    }

    // MARK: Unsaved Changes Kept

    /// What the screen says above the text when it opens on changes kept
    /// from an editor that never closed, because iOS ended TextMouth
    /// (`PhoneFileEditorDrafts`).
    static var draftRestored: String {
        // Translators: Shown above the text in the iPhone's editor when it opens on changes the person made earlier and never saved, because the app was closed by the system meanwhile. Save and Cancel are the editor's two buttons; use the words this language uses for those buttons.
        InterfaceText.line("phoneFileEditor.draftRestored", "This text has your changes from last time, which were not saved. Save keeps them, and Cancel discards them.")
    }

    /// Said after `draftRestored` when what is saved is no longer the text
    /// those changes were made to: another device, or a rebuild, changed it.
    static var draftOverChangedText: String {
        // Translators: Shown in the iPhone's editor after the sentence about unsaved changes from last time, when the saved text was changed meanwhile (by another device, for example). Save is the editor's button; use the word this language uses for it.
        InterfaceText.line("phoneFileEditor.draftOverChangedText", "What is saved has changed since then, and Save replaces it with this text.")
    }

    // MARK: Why the Editor Did Not Open

    /// Why a text is not opened: it is larger than the editor takes. Said
    /// after the sentence that names what could not be opened, as in
    /// "Couldn't open the text of Harbour Pilots: It is 9 MB, and the
    /// editor on iPhone takes up to 8 MB."
    static func tooLarge(bytes: Int, limit: Int) -> String {
        let size = bytes.interfaceFileSize()
        let most = limit.interfaceFileSize()
        // Translators: Why the iPhone's editor did not open a text, said after a sentence that names the text. The first %@ is the text's size, such as "9 MB"; the second is the largest size the editor opens.
        return InterfaceText.line("phoneFileEditor.tooLarge", "It is \(size), and the editor on iPhone takes up to \(most).")
    }
}

// MARK: - The Book's Edit Commands

/// A command of the iPhone that opens something of a book's in the editor
/// (FR84), in the reader's Book Actions menu and on the book's Library row,
/// each only for a book the Mac offers its command for. A plain type, so the
/// Mac's test host reads what a menu offers for a book.
enum PhoneBookEditCommand: Hashable, Sendable, CaseIterable {
    /// Edit Text…: the book's text, or a transcribed audiobook's transcript
    /// text, as the Mac's Edit Text commands open it.
    case editText
    /// Edit Manifest…: an audiobook of tracks' manifest.json, as the Mac's
    /// Edit Manifest commands open it.
    case editManifest

    /// The command's name.
    var title: String {
        switch self {
        case .editText: return PhoneFileEditorWording.editText
        case .editManifest: return PhoneFileEditorWording.editManifest
        }
    }

    /// Whether the command is offered for `book`, by the Mac's own rules,
    /// never a copy of them: Edit Text… for a text book that is no feed's
    /// article and has no password, and for an audiobook that
    /// `isTranscribed` (`BookTextEditSessions.canEditText`); Edit Manifest…
    /// for an audiobook of the library's own whose audio `isTrackFolder`, a
    /// folder of tracks played one per heading
    /// (`BookManifestEditing.canEditManifest`).
    func isOffered(for book: Book, isTranscribed: Bool, isTrackFolder: Bool) -> Bool {
        switch self {
        case .editText: return BookTextEditSessions.canEditText(of: book, isTranscribed: isTranscribed)
        case .editManifest: return BookManifestEditing.canEditManifest(of: book, isTrackFolder: isTrackFolder)
        }
    }

    /// The commands offered for `book`, in the Mac's order: Edit Text…, then
    /// Edit Manifest….
    static func commands(for book: Book, isTranscribed: Bool, isTrackFolder: Bool) -> [PhoneBookEditCommand] {
        allCases.filter { $0.isOffered(for: book, isTranscribed: isTranscribed, isTrackFolder: isTrackFolder) }
    }

    /// The commands the reader's Book Actions menu offers for `reader`'s
    /// book, as the library holds it now. What the open reader shows
    /// answers the two questions a row cannot: an audiobook is transcribed
    /// when its reader shows its transcript's text, and plays a folder of
    /// tracks when its reader plays one track per heading. The app's stores
    /// are asked too (`TranscribedBooks`, `TrackFolderBooks`), which know of
    /// a transcript the reader has yet to show.
    @MainActor
    static func commands(for reader: ReaderViewModel) -> [PhoneBookEditCommand] {
        let book = reader.libraryViewModel.bookByID(reader.book.id) ?? reader.book
        let isTranscribed = reader.content?.transcript != nil || TranscribedBooks.shared.contains(book.id)
        let isTrackFolder = reader.content?.contentIndex.audioLayout == .multiFile || TrackFolderBooks.shared.contains(book.id)
        return commands(for: book, isTranscribed: isTranscribed, isTrackFolder: isTrackFolder)
    }
}
