import SwiftUI
import TextMouthBase
import TextMouthParsers

#if os(macOS)
extension FocusedValues {
    /// Return starts a paragraph here, even in a simple book's editor.
    @Entry var typingBookDescription: Bool?
}

/// Edit Details… of Book Settings on the Mac (FR112): the text fields the
/// book's kind has. Each editor keeps what it opened with, so its save changes,
/// and marks as edited by hand, only what the listener changed in it
/// (`Book.MetadataEdit`), whatever the library made of the book meanwhile.
struct BookDetailsEditor: View {
    /// The settings the editor is opened from, which save what it edits.
    let model: BookSettingsModel
    /// What was known of the book's file as the editor opened. A reader can
    /// read the file's details only later: other fields then would take what
    /// was typed with them.
    @State private var info: LibraryBookInfo

    /// The editor of the book of `model`.
    init(model: BookSettingsModel) {
        self.model = model
        _info = State(initialValue: model.info)
    }

    var body: some View {
        let book = model.book
        // Only the two public names are editable while a password keeps
        // the original details inside the file, even in an unlocked reader.
        switch book.isProtectedForDisplay ? LibraryBookInfo.simple : info {
        case .epub(let metadata, _):
            EPUBMetadataEditor(
                metadata: metadata, canWriteToFile: book.format == .epub, editedByHand: book.fieldsEditedByHand
            ) { edited, opened, writeToFile in
                model.save(edited, openedAs: opened, writingToFile: writeToFile)
            }
        case .audio(let metadata, _):
            AudioMetadataEditor(audioMetadata: metadata, editedByHand: book.fieldsEditedByHand) { edited, opened in
                model.save(edited, openedAs: opened)
            }
        case .simple:
            SimpleDetailsEditor(book: book, library: model.library)
        }
    }
}

/// The sheet around the format's own fields. Cancel is the only way to close
/// without saving. Keep the error beside the buttons so a failed write never
/// costs the user their edits. As it closes, VoiceOver goes back to the button
/// it was opened from.
private struct MetadataEditorChrome<Fields: View>: View {
    @Environment(\.dismiss) private var dismiss
    @FocusedValue(\.typingBookDescription) private var typingDescription

    /// Read the field again at Save, even before the next redraw.
    @Binding var title: String
    let openedTitle: String
    let saveLabel: String
    /// Keep a simple book's plain Return shortcut in its one-line fields.
    /// Every editor uses Command-Return while typing a description.
    var saveModifiers: EventModifiers = .command
    var canSave = true
    @Binding var failureMessage: String?
    let onSave: (DismissAction) -> Void
    @ViewBuilder let fields: () -> Fields

    var body: some View {
        VStack(spacing: 0) {
            // The heading alone: the Cancel button below, with Escape, is the
            // one way to close without saving. A Close button here did the
            // same, so VoiceOver met two controls for it.
            HStack {
                Text(BookSettingsWording.editDetails).sectionHeading()
                Spacer()
            }
            .padding()

            Divider()

            // A byline can be dozens of rows. The title and both ways to
            // leave stay in reach while the fields scroll.
            ScrollView {
                Form { fields() }.padding()
            }

            Divider()

            // Why the last save failed, beside the buttons that can try again.
            if let failureMessage {
                OperationFailureNotice(message: failureMessage)
                    .padding([.horizontal, .top])
            }

            HStack {
                Button(CommonWording.cancel) { dismiss() }
                    .keyboardShortcut(.escape, modifiers: [])
                Spacer()
                Button(CommonWording.save, action: save)
                    .keyboardShortcut(.return, modifiers: typingDescription == true ? .command : saveModifiers)
                    .accessibilityLabel(saveLabel)
                    .disabled(!canSave)
            }
            .padding()
        }
        .frame(width: 450, height: 480)
        .navigationTitle(SentenceWording.labelled(BookSettingsWording.editDetails, title))
        .escapeInFieldsPressesCancel()
        .background { VoiceOverFocus(returnsVoiceOverOnClose: true) }
    }

    /// Refuse an emptied title before either editor dismisses or changes the library.
    private func save() {
        if Book.MetadataEdit.clearsTitle(opened: openedTitle, edited: title) {
            failureMessage = MetadataEditorWording.titleCleared
            VoiceOverAnnouncer.announce(MetadataEditorWording.titleCleared)
            return
        }
        onSave(dismiss)
    }
}

/// How the two editors say which fields the user has edited by hand.
@MainActor
private struct MetadataEditorLabels {
    let editedByHand: Set<Book.MetadataField>

    /// Include the hand-edit marker in the control's own label.
    func fieldLabel(_ label: String, for field: Book.MetadataField) -> String {
        MetadataEditorWording.fieldLabel(label, for: field, in: editedByHand)
    }

    /// The original values decide which details appear, even as the user types.
    func detailsFields(
        _ details: Binding<NamedDetails>, publication: Binding<BookPublication>, openedWith opened: Book.MetadataValues, isAudiobook: Bool
    ) -> some View {
        BookDetailsFields(details, publication: publication, openedWith: opened, isAudiobook: isAudiobook, editedByHand: editedByHand) { name, field, text in
            TextField(name, text: text)
                .accessibilityLabel(fieldLabel(name, for: field))
        }
    }
}

// MARK: - Any Other Book

/// The title, the author, and the details of a book whose file keeps none of its
/// own: plain text, Markdown, a web page.
struct SimpleDetailsEditor: View {
    let book: Book
    let library: LibraryViewModel
    @State private var title: String
    @State private var author: String
    /// The book's series, its number there, and its narrator (FR110, FR114).
    @State private var details: NamedDetails
    @State private var openedDetails: NamedDetails
    @State private var publication: BookPublication
    /// What the sheet opened with, as Save stores it, for as long as it is open.
    @State private var opened: Book.MetadataValues
    private let labels: MetadataEditorLabels

    /// The editor of `book` in `library`.
    init(book: Book, library: LibraryViewModel) {
        self.book = book
        self.library = library
        let details = book.namedDetails
        _title = State(initialValue: book.title)
        _author = State(initialValue: book.author)
        _details = State(initialValue: details)
        _openedDetails = State(initialValue: details)
        _publication = State(initialValue: book.publication)
        _opened = State(initialValue: SimpleBookDetails.values(title: book.title, author: book.author, details: details, publication: book.publication))
        labels = MetadataEditorLabels(editedByHand: book.fieldsEditedByHand)
    }

    /// What Save gives the library, or nil while the title is blank.
    private var edit: Book.MetadataEdit? {
        SimpleBookDetails.edit(from: opened, title: title, author: author, details: details, before: openedDetails, publication: publication)
    }

    var body: some View {
        MetadataEditorChrome(
            title: $title, openedTitle: opened[.title] ?? "", saveLabel: CommonWording.save, saveModifiers: [],
            canSave: edit != nil && publication.canSave(over: opened[.language], isbn: opened[.isbn]), failureMessage: .constant(nil), onSave: save
        ) {
            TextField(MetadataEditorWording.titleField, text: $title)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.bookTitleLabel, for: .title))
            if book.isProtectedForDisplay {
                TextField(MetadataEditorWording.authorField, text: $author)
                    .accessibilityLabel(labels.fieldLabel(LibrarySheetWording.bookAuthorLabel, for: .author))
                Text(MetadataEditorWording.protectedDetails)
            } else {
                BookNameFields($author, details: $details, label: LibrarySheetWording.bookAuthorLabel, typed: labels.editedByHand)
                labels.detailsFields($details, publication: $publication, openedWith: opened, isAudiobook: book.format.isAudio)
            }
        }
    }

    /// Closes first, so that the library's change doesn't take the focus, and
    /// then saves what the user changed here, and only that, to the row as it is
    /// by then.
    private func save(_ dismiss: DismissAction) {
        guard let edit else { return }
        let library = library, book = book
        dismiss()
        DispatchQueue.main.async { library.saveDetails(edit, of: book) }
    }
}

// MARK: - Audio

/// The audiobook editor keeps the original and edited values in state.
/// A library refresh can rebuild the sheet while the user types. Save
/// compares against that original so it changes only the user's fields.
struct AudioMetadataEditor: View {
    @State private var editedAudioMetadata: AudioMetadata
    @State private var openedAudioMetadata: AudioMetadata
    @State private var failureMessage: String?
    private let labels: MetadataEditorLabels
    private let onSave: (AudioMetadata, AudioMetadata) -> Void

    /// Seed both copies once.
    init(
        audioMetadata: AudioMetadata,
        editedByHand: Set<Book.MetadataField> = [],
        onSave: @escaping (_ edited: AudioMetadata, _ opened: AudioMetadata) -> Void
    ) {
        _editedAudioMetadata = State(initialValue: audioMetadata)
        _openedAudioMetadata = State(initialValue: audioMetadata)
        labels = MetadataEditorLabels(editedByHand: editedByHand)
        self.onSave = onSave
    }

    var body: some View {
        MetadataEditorChrome(
            title: $editedAudioMetadata.title, openedTitle: openedAudioMetadata.title,
            saveLabel: MetadataEditorWording.saveAudioLabel,
            canSave: editedAudioMetadata.publication.canSave(over: openedAudioMetadata.publication),
            failureMessage: $failureMessage,
            onSave: saveAudioAfterClosing
        ) {
            audioFields
        }
        .clearingFailure($failureMessage, whenChanged: editedAudioMetadata.title)
    }

    /// Capture both snapshots before closing. The update that can move
    /// window focus must wait until the next turn of the main queue.
    private func saveAudioAfterClosing(_ dismiss: DismissAction) {
        let audioMeta = editedAudioMetadata
        let opened = openedAudioMetadata
        let saveAudio = onSave
        dismiss()
        DispatchQueue.main.async { saveAudio(audioMeta, opened) }
    }

    /// The fields of an audiobook: title, artist, the details every
    /// book may have, album, genre, year, each labeled "edited by hand" when
    /// the user typed it.
    private var audioFields: some View {
        Section {
            TextField(MetadataEditorWording.titleField, text: $editedAudioMetadata.title)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.bookTitleLabel, for: .title))

            BookNameFields($editedAudioMetadata.artist, details: $editedAudioMetadata.details,
                           label: MetadataEditorWording.artistLabel, typed: labels.editedByHand, artist: true)

            labels.detailsFields(
                $editedAudioMetadata.details, publication: $editedAudioMetadata.publication,
                openedWith: Book.MetadataField.values(in: openedAudioMetadata), isAudiobook: true
            )

            TextField(MetadataEditorWording.albumField, text: $editedAudioMetadata.album)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.albumLabel, for: .audioAlbum))

            TextField(MetadataEditorWording.genreField, text: $editedAudioMetadata.genre)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.genreField, for: .audioGenre))

            TextField(MetadataEditorWording.yearField, text: $editedAudioMetadata.year)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.yearField, for: .audioYear))
        }
    }
}

// MARK: - EPUB

/// The rich text editor can also show metadata for a book whose file
/// cannot be written. Only an EPUB can offer the write-back switch.
struct EPUBMetadataEditor: View {
    @State private var editedEPUBMetadata: EPUBMetadata
    @State private var openedEPUBMetadata: EPUBMetadata
    @State private var writeToFile = false
    @State private var failureMessage: String?
    private let canWriteToFile: Bool
    private let labels: MetadataEditorLabels
    private let onSave: (EPUBMetadata, EPUBMetadata, Bool) -> OperationOutcome

    /// Keep the edits and their baseline through every rebuild of the open sheet.
    init(
        metadata: EPUBMetadata,
        canWriteToFile: Bool,
        editedByHand: Set<Book.MetadataField> = [],
        onSave: @escaping (_ edited: EPUBMetadata, _ opened: EPUBMetadata, _ writeToFile: Bool) -> OperationOutcome
    ) {
        _editedEPUBMetadata = State(initialValue: metadata)
        _openedEPUBMetadata = State(initialValue: metadata)
        self.canWriteToFile = canWriteToFile
        labels = MetadataEditorLabels(editedByHand: editedByHand)
        self.onSave = onSave
    }

    /// The library's copy is written only if the book permits it and the user asks.
    private var writesToFile: Bool { canWriteToFile && writeToFile }

    var body: some View {
        MetadataEditorChrome(
            title: $editedEPUBMetadata.title, openedTitle: openedEPUBMetadata.title,
            saveLabel: EPUBMetadataSaveWording.saveButtonLabel(writesToFile: writesToFile),
            canSave: editedEPUBMetadata.publication.canSave(over: openedEPUBMetadata.publication),
            failureMessage: $failureMessage, onSave: saveEPUB
        ) {
            epubFields
            epubWriteBackSection
        }
        .clearingFailure($failureMessage, whenChanged: Book.MetadataField.values(in: editedEPUBMetadata))
        .clearingFailure($failureMessage, whenChanged: editedEPUBMetadata.details)
        .clearingFailure($failureMessage, whenChanged: writesToFile)
    }

    /// A failed write has already been announced. Leave the sheet open for a retry.
    private func saveEPUB(_ dismiss: DismissAction) {
        let outcome = onSave(editedEPUBMetadata, openedEPUBMetadata, writesToFile)
        if outcome.succeeded {
            dismiss()
        } else {
            failureMessage = outcome.failureMessage
        }
    }

    /// The fields of an EPUB: title, author, the details every book may
    /// have, publisher, publication date, each labeled "edited by hand" when
    /// the user typed it.
    private var epubFields: some View {
        Section {
            TextField(MetadataEditorWording.titleField, text: $editedEPUBMetadata.title)
                .accessibilityLabel(labels.fieldLabel(MetadataEditorWording.bookTitleLabel, for: .title))

            BookNameFields($editedEPUBMetadata.author, details: $editedEPUBMetadata.details,
                           label: MetadataEditorWording.authorField, typed: labels.editedByHand)

            labels.detailsFields(
                $editedEPUBMetadata.details, publication: $editedEPUBMetadata.publication,
                openedWith: Book.MetadataField.values(in: openedEPUBMetadata), isAudiobook: false
            )
        }
    }

    /// The choice to write the edits into the library's copy of the EPUB
    /// file as well. Its title, which VoiceOver reads as its label, its
    /// hint, and its note all say which file that is: the copy TextMouth
    /// keeps in its library, never the file the book was imported from
    /// (TODO A09).
    @ViewBuilder
    private var epubWriteBackSection: some View {
        if canWriteToFile {
            Section {
                Toggle(EPUBMetadataSaveWording.writeBackToggleTitle, isOn: $writeToFile)
                    .accessibilityHint(EPUBMetadataSaveWording.writeBackToggleHint)

                if writeToFile {
                    Text(EPUBMetadataSaveWording.writeBackNote)
                        .font(.caption)
                        .foregroundColor(.orange)
                }
            }
        }
    }
}

#endif

/// What Save makes of the title, author, and details typed for a book whose file
/// keeps none of its own, in both apps' editors.
enum SimpleBookDetails {
    /// `title`, `author`, and `details` as Save stores them: each less the
    /// spaces around it.
    static func values(
        title: String, author: String, details: NamedDetails = NamedDetails(), publication: BookPublication? = nil
    ) -> Book.MetadataValues {
        var values = Book.MetadataField.values(in: details, publication: publication)
        values[.title] = title
        values[.author] = author
        return values.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// What Save gives the library for the `title`, `author`, and `details`
    /// typed in a sheet that opened with `opened`
    /// (`values(title:author:details:)`): what was typed, less the spaces
    /// around it, beside what the sheet opened with; or nil when the title is
    /// blank: a book keeps a title, since the library shows and sorts it by
    /// that, so Save is unavailable until one is typed. A title whose only
    /// change is the spaces Save trims, as one taken from a file named
    /// "Notes .txt" has, is no change, since what the sheet opened with is
    /// trimmed the same way.
    static func edit(
        from opened: Book.MetadataValues, title: String, author: String, details: NamedDetails = NamedDetails(),
        before: NamedDetails? = nil, publication: BookPublication? = nil
    ) -> Book.MetadataEdit? {
        let saved = values(title: title, author: author, details: details, publication: publication)
        guard let savedTitle = saved[.title], !savedTitle.isEmpty else { return nil }
        return Book.MetadataEdit(opened: opened, saved: saved, before: before, after: details)
    }
}

// MARK: - Wording

/// The words of a book's details, in Book Settings and in its Edit Details….
enum MetadataEditorWording {
    /// A wrapped book keeps only its two public names outside the password.
    static var protectedDetails: String {
        // Translators: Limit on editing a password-protected book.
        InterfaceText.line("metadataEditor.protectedDetails", "Only the title and first author can be changed while this book has a password.")
    }

    // MARK: The sheet

    /// What VoiceOver says for Save in an audiobook's sheet.
    static var saveAudioLabel: String {
        // Translators: VoiceOver label of Save button in audiobook Edit Details.
        InterfaceText.line("metadataEditor.saveAudioLabel", "Save metadata changes")
    }
    // MARK: Editable fields: what the screen shows

    /// The title field's name.
    static var titleField: String {
        // Translators: Field label (marker, recording, Edit Details) and Sort option (books and feed-only views).
        InterfaceText.line("common.title", "Title")
    }
    /// The audiobook artist field's name.
    static var artistField: String {
        // Translators: Edit Details field label for audiobook artist.
        InterfaceText.line("metadataEditor.artistField", "Artist")
    }
    /// The audiobook album field's name.
    static var albumField: String {
        // Translators: Edit Details field label for audiobook album.
        InterfaceText.line("metadataEditor.albumField", "Album")
    }
    /// The audiobook genre field's name, which VoiceOver also reads.
    static var genreField: String {
        // Translators: Visible and VoiceOver label of audiobook genre field in Edit Details.
        InterfaceText.line("metadataEditor.genreField", "Genre")
    }
    /// The audiobook year field's name, which VoiceOver also reads.
    static var yearField: String {
        // Translators: Visible and VoiceOver label of audiobook year field in Edit Details.
        InterfaceText.line("metadataEditor.yearField", "Year")
    }
    /// The EPUB author field's name, which VoiceOver also reads.
    static var authorField: String {
        // Translators: Edit Details field label (VoiceOver); Sort menu, view editor, window title, announcements.
        InterfaceText.line("common.author", "Author")
    }
    /// The EPUB publisher field's name, which VoiceOver also reads.
    static var publisherField: String {
        // Translators: Visible and VoiceOver label of publisher field in Edit Details.
        InterfaceText.line("metadataEditor.publisherField", "Publisher")
    }
    /// The EPUB publication date field's name.
    static var publicationDateField: String {
        // Translators: Edit Details field label for publication date.
        InterfaceText.line("metadataEditor.publicationDateField", "Publication Date")
    }

    // MARK: Editable fields: what VoiceOver says

    /// What VoiceOver says for the title field.
    static var bookTitleLabel: String {
        // Translators: VoiceOver label of book title field in Edit Details.
        InterfaceText.line("metadataEditor.bookTitleLabel", "Book title")
    }
    /// What VoiceOver says for an audiobook's artist field, which holds the
    /// book's author; the narrator has a line of their own
    /// (`BookDetailsWording.narratorField`).
    static var artistLabel: String {
        // Translators: VoiceOver label of Edit Details artist or author field (separate from narrator).
        InterfaceText.line("metadataEditor.artistOrAuthorLabel", "Artist or author")
    }
    /// What VoiceOver says for an audiobook's album field.
    static var albumLabel: String {
        // Translators: VoiceOver label of audiobook album field in Edit Details.
        InterfaceText.line("metadataEditor.albumLabel", "Album name")
    }
    /// What VoiceOver says for an EPUB's publication date field.
    static var publicationDateLabel: String {
        // Translators: VoiceOver label of publication date field in Edit Details.
        InterfaceText.line("metadataEditor.publicationDateLabel", "Publication date")
    }

    // MARK: Read-only rows

    /// The audiobook's duration row.
    static var durationRow: String {
        // Translators: Headings display picker choice (heading length); Book Settings audiobook length row.
        InterfaceText.line("common.duration", "Duration")
    }
    /// The audiobook's file format row.
    static var formatRow: String {
        // Translators: Book Settings audiobook row; Export audio format pop-up; Library view filter condition.
        InterfaceText.line("common.format", "Format")
    }
    /// The ISBN row.
    static var isbnRow: String {
        // Translators: Book Settings row label for book ISBN.
        InterfaceText.line("metadataEditor.isbnRow", "ISBN")
    }

    /// The two ISBN lengths the editor recognizes.
    static var isbnHint: String {
        // Translators: ISBN field hint and validation. ISBN-10 and ISBN-13 are book number formats.
        InterfaceText.line("metadataEditor.isbnHint", "Enter a valid ISBN-10 or ISBN-13, or leave this field blank.")
    }
    /// The language code expected in an edited book and its exports.
    static var languageHint: String {
        // Translators: Language field hint and validation. Keep en and fr-CA as examples of language tags.
        InterfaceText.line("metadataEditor.languageHint", "Enter a language code such as en or fr-CA, or leave this field blank.")
    }

    /// The language row.
    static var languageRow: String {
        // Translators: Book Settings row; braille code pop-up (Settings/Export); Voice settings pop-up and label.
        InterfaceText.line("common.language", "Language")
    }
    /// The identifier row.
    static var identifierRow: String {
        // Translators: Book Settings row label for book identifier code.
        InterfaceText.line("metadataEditor.identifierRow", "Identifier")
    }
    /// The EPUB version row.
    static var epubVersionRow: String {
        // Translators: Book Settings row label for EPUB version.
        InterfaceText.line("metadataEditor.epubVersionRow", "EPUB Version")
    }

    // MARK: Hand edits and refusals

    /// What VoiceOver reads after the label of a field the user edited by
    /// hand (`Book.fieldsEditedByHand`), so the user knows which values are
    /// their own: "Book title, edited by hand".
    static var editedByHand: String {
        // Translators: Spoken after a user-edited field name; lowercase after comma.
        InterfaceText.line("metadataEditor.editedByHand", "edited by hand")
    }

    /// The accessibility label of the control for `field`: `label`, with
    /// `editedByHand` after it when `typed`, the fields of the book the user
    /// edited by hand, has the field.
    static func fieldLabel(_ label: String, for field: Book.MetadataField, in typed: Set<Book.MetadataField>) -> String {
        let label = field == .publicationDate ? publicationDateLabel : label
        guard typed.contains(field) else { return label }
        // Translators: VoiceOver label of a user-edited field in Edit Details. %@: field name (like "Book title").
        return InterfaceText.line("metadataEditor.fieldLabel", "\(label), edited by hand")
    }

    /// What the editor says when Save is pressed after the title was
    /// emptied.
    static var titleCleared: String {
        SentenceWording.joined([
            // Translators: First sentence of save error when book title is empty.
            InterfaceText.line("metadataEditor.titleCleared.empty", "Could not save: the book's title is empty."),
            // Translators: Second sentence of empty-title save error.
            InterfaceText.line("metadataEditor.titleCleared.again", "Type a title, then save again."),
        ])
    }

    /// When the book titled `title` has left the library, so its edit has
    /// nowhere to go: "Could not save metadata: “Notes” is no longer in the
    /// library. Nothing was changed."
    static func notInLibrary(title: String) -> String {
        SentenceWording.joined([
            // Translators: First sentence of metadata save error when book left library. %@: book title.
            InterfaceText.line("metadataEditor.notInLibrary", "Could not save metadata: “\(title)” is no longer in the library."),
            // Translators: Last sentence of save-failure message or re-read refusal.
            InterfaceText.line("common.nothingWasChanged", "Nothing was changed."),
        ])
    }
}
